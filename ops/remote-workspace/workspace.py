#!/usr/bin/env python3
"""Workspace générique (#862) : projection YAML, plan observé et application locale.

Le contrôleur n'installe pas d'agent et n'active aucun processus. Les quatre
capacités utilisent le protocole/journal commun ; les credentials restent ciblés.
"""
from __future__ import annotations
import argparse
import fcntl
import hashlib
import importlib.util
import json
import os
from pathlib import Path, PurePosixPath
import re
import shlex
import socket
import stat
import subprocess
import sys
import tempfile
import uuid

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import convergence as cv


def require(ok, code):
    cv.require(ok, code)


def module(name):
    spec = importlib.util.spec_from_file_location(name.replace('-', '_'), HERE / (name + '.py'))
    result = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(result)
    return result


def sha(value):
    return hashlib.sha256(value).hexdigest()


def path(value):
    return str(module('agent-contract').path(value))


def run(argv, *, env=None, cwd=None, timeout=120):
    """Aucun stderr, URL d'auth ou contenu de credential n'est réémis."""
    clean = {k: v for k, v in os.environ.items() if k in ('PATH', 'HOME', 'USER', 'LANG', 'TERM')}
    clean.update(GIT_CONFIG_NOSYSTEM='1', GIT_CONFIG_GLOBAL='/dev/null', GIT_TERMINAL_PROMPT='0')
    clean.update(env or {})
    try:
        p = subprocess.run(argv, cwd=cwd, env=clean, stdin=subprocess.DEVNULL, capture_output=True, timeout=timeout)
    except (OSError, subprocess.TimeoutExpired):
        raise cv.Refused('command-unavailable-or-timeout') from None
    require(p.returncode == 0, 'command-refused')
    return p.stdout


def ssh_command(access):
    return ['ssh', '-F', '/dev/null', '-i', access['ssh_key'], '-p', str(access.get('ssh_port', 22)),
            '-o', 'IdentityAgent=none', '-o', 'IdentitiesOnly=yes', '-o', 'ForwardAgent=no',
            '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=yes', '-o', 'ConnectTimeout=10',
            '-o', 'UserKnownHostsFile=' + access['known_hosts']]


def declarations(host, hosts, agents):
    """Une seule source : workspaces locaux dans capabilities.yaml, agent par référence.

    Les anciens agents conservent leur workspace incorporé. Ils ne sont jamais
    convertis ou activés implicitement et restent indiqués legacy/unverified.
    """
    c = hosts[host]['capabilities'] or {}
    values, contracts = [], []
    contract = module('agent-contract')
    for w in c.get('workspaces', []):
        require(w['service'].split('/')[0] == host, 'workspace-service-host')
        from fleet import validate_target
        validate_target(w['service'], hosts)
        a = None
        if w['agent'] is not None:
            ref = agents.get(w['agent'])
            require(ref is not None and ref['host'] == host, 'workspace-agent-host')
            a = ref['declaration']
            require(a.get('workspace_ref') == w['project'], 'workspace-agent-reference')
        root = w['root']
        runtime = None
        if a:
            dev = a.get('development', {})
            engine = a['engine']
            role = dev.get('role', 'development-cli')
            runtime = {'engine': engine, 'role': role,
                       'executable': a.get('executables', {}).get(engine, '/usr/local/bin/' + engine),
                       'profile': dev.get('profile', root + ('/profile' if engine == 'pi' else '/hermes-home')),
                       'resources': dev.get('resources', '/opt/infra/pi/current/base' if engine == 'pi' else '/opt/infra/hermes/skills'),
                       'service': dev.get('service')}
        study = {'contract_version': 1, 'host': host, 'project': w['project'],
                 'workspace': {k: w[k] for k in ('root', 'checkout', 'adoption')}, 'agent': runtime,
                 'access': {k: w['access'][k] for k in ('ssh_key', 'known_hosts', 'api_config', 'requested_operations')},
                 'backup': {k: w['backup'][k] for k in ('workspace_contract', 'runtime_contract')}}
        contracts.append(study)
        p = contract.render(study)
        require(len(set(w['variants'])) == len(w['variants']), 'duplicate-variant')
        for v in w['variants']:
            contract.name(v)
        if runtime and runtime['role'] == 'existing-service':
            require(not w['variants'], 'shared-service-variants-undefined')
        locations = [w['checkout']] + [w['checkout'] + '.' + v for v in w['variants']]
        for checkout in locations:
            require(not contract.overlaps(contract.path(checkout), contract.path(root + '/sessions')), 'variant-sessions-collision')
            if runtime:
                require(not contract.overlaps(contract.path(checkout), contract.path(runtime['profile'])), 'variant-profile-collision')
        p.update(service=w['service'], origin=w['origin'], variants=list(w['variants']),
                 terminal_executable=path((a or {}).get('executables', {}).get('tuios', w.get('tuios_executable', '/usr/local/bin/tuios'))))
        require(not contract.overlaps(contract.path(p['terminal_executable']), contract.path(root)), 'terminal-executable-in-workspace')
        p['access'].update(ssh_port=w['access'].get('ssh_port', 22), api_origin=w['access']['api_origin'])
        # Auteur des commits : facultatif, valeurs littérales, aucune dérivation implicite.
        ident = w.get('git_identity')
        if ident:
            require(re.fullmatch(r'[^\x00-\x1f\x7f<>]{1,100}', ident['name']) and
                    re.fullmatch(r'[A-Za-z0-9._%+-]{1,64}@[A-Za-z0-9.-]{1,190}', ident['email']), 'invalid-git-identity')
        p['git_identity'] = {'name': ident['name'], 'email': ident['email']} if ident else None
        p['backup'].update({k: w['backup'][k] for k in ('repository', 'password_file', 'state')})
        from urllib.parse import urlsplit
        u = urlsplit(p['access']['api_origin'])
        require(u.scheme == 'https' or u.scheme == 'http' and u.hostname in ('127.0.0.1', 'localhost', '::1'), 'insecure-api-origin')
        require(u.netloc and not u.username and not u.password and u.path in ('', '/') and not u.query and not u.fragment, 'invalid-api-origin')
        for k in ('repository', 'password_file', 'state'):
            q = contract.path(p['backup'][k])
            require(not contract.overlaps(q, contract.path(root)), 'backup-state-in-workspace')
        values.append(p)
    contract.render_many(contracts)
    require(len({p['project'] for p in values}) == len(values), 'duplicate-workspace-project')
    for p in values:
        parts = p['origin'].split(':', 1)[1][:-4].split('/')
        require(len(parts) == 2 and all(x not in ('.', '..') for x in parts), 'invalid-origin-path')
        backup_paths = [contract.path(p['backup'][k]) for k in ('repository', 'password_file', 'state')]
        require(not any(contract.overlaps(x, y) for i, x in enumerate(backup_paths) for y in backup_paths[i + 1:]), 'backup-path-collision')
        for a in agents.values():
            legacy = a['declaration'].get('workspace', {}).get('root')
            if a['host'] == host and legacy:
                require(not contract.overlaps(contract.path(legacy), contract.path(p['workspace']['root'])), 'legacy-workspace-collision')
            if a['host'] == host and a['declaration'].get('workspace_ref') == p['project']:
                require(a['declaration']['name'] == next(w['agent'] for w in c['workspaces'] if w['project'] == p['project']), 'orphan-agent-workspace-reference')
    for p in values:
        for q in values:
            if p is q:
                continue
            require(not contract.overlaps(contract.path(p['terminal_executable']), contract.path(q['workspace']['root'])), 'terminal-cross-workspace')
            for k in ('repository', 'password_file', 'state'):
                require(not contract.overlaps(contract.path(p['backup'][k]), contract.path(q['workspace']['root'])), 'cross-workspace-backup-path')
    return values


def launch_body(p, variant=''):
    root = p['workspace']['root']
    checkout = p['workspace']['checkout'] + ('.' + variant if variant else '')
    context = root + '/context' + ('.' + variant if variant else '') + '.md'
    sessions = root + '/sessions' + ('/' + variant if variant else '/main')
    lines = ['#!/bin/sh', '# Managed by infra remote-workspace', 'set -eu', 'umask 077',
             'unset SSH_AUTH_SOCK GIT_SSH GIT_SSH_COMMAND GIT_CONFIG_COUNT',
             'export PATH=/usr/local/bin:/usr/bin:/bin',
             'export GITEA_CONFIG_PATH=' + shlex.quote(p['access']['api_config']),
             'cd ' + shlex.quote(checkout)]
    rt = p['runtime']
    if not rt:
        lines += ['exec /bin/bash --noprofile --norc "$@"']
    else:
        require(rt['role'] == 'development-cli', 'service-launch-forbidden')
        for k, v in rt['environment'].items():
            lines += ['export ' + k + '=' + shlex.quote(v)]
        argv = [rt['executable']]
        if rt['engine'] == 'pi':
            argv += ['--session-dir', sessions, '--append-system-prompt', context]
        # Hermes conserve ses propres sessions/configurations natives. Aucun gateway.
        lines += ['exec ' + shlex.join(argv) + ' "$@"']
    return '\n'.join(lines) + '\n'


def layout(p):
    root = p['workspace']['root']
    dirs = {root, root + '/bin', root + '/sessions', root + '/sessions/main'}
    if p['runtime'] and p['runtime']['role'] == 'development-cli':
        dirs.add(p['runtime']['profile'])
    files = {}
    for v in [''] + p['variants']:
        if v:
            dirs.add(root + '/sessions/' + v)
        suffix = '.' + v if v else ''
        files[root + '/context' + suffix + '.md'] = ('# ' + p['project'] + suffix + '\nWorkspace de développement sur ' + p['host'] + '.\n', 0o600)
        if not p['runtime'] or p['runtime']['role'] == 'development-cli':
            files[root + '/bin/' + p['project'] + suffix] = (launch_body(p, v), 0o700)
    return dirs, files


class Target:
    def __init__(self, prefix='/'):
        self.prefix = Path(prefix).resolve()

    def physical(self, value):
        return self.prefix / path(value).lstrip('/')

    def check_chain(self, value):
        """Ne jamais suivre un lien de répertoire, même au-dessus du workspace."""
        dest = self.physical(value)
        for p in reversed([dest, *dest.parents]):
            if p == self.prefix or self.prefix in p.parents:
                try:
                    s = p.lstat()
                except FileNotFoundError:
                    continue
                require(not stat.S_ISLNK(s.st_mode), 'path-symlink')
                if p != dest:
                    require(stat.S_ISDIR(s.st_mode), 'parent-not-directory')
        return dest

    def git(self, checkout, *args):
        dest = self.check_chain(checkout)
        g = dest / '.git'
        require(g.is_dir() and not g.is_symlink(), 'checkout-not-standalone-git')
        for control in (dest, g, g / 'config', g / 'HEAD', g / 'objects', g / 'refs', g / 'objects/info/alternates'):
            f = self.check_chain('/' + control.relative_to(self.prefix).as_posix())
            if f.exists():
                require(f.stat().st_uid == os.geteuid() and not (f.stat().st_mode & 0o022), 'foreign-git-control')
        require(not (g / 'objects/info/alternates').exists(), 'git-alternate-objects-unsupported')
        return run(['git', '-c', 'core.fsmonitor=false', '-c', 'core.hooksPath=/dev/null', '-C', str(dest), *args]).decode().strip()

    def resources(self, p, *, owned_creation=False):
        dirs, files = layout(p)
        root = p['workspace']['root']
        receipt_path = root + '/.infra-workspace.json'
        receipt = {}
        try:
            f = self.check_chain(receipt_path)
            if f.exists():
                require(f.is_file() and f.stat().st_uid == os.geteuid() and stat.S_IMODE(f.stat().st_mode) == 0o600, 'invalid-receipt')
                receipt = json.loads(f.read_text())
                require(set(receipt) == {'project', 'files'} and receipt['project'] == p['project'] and isinstance(receipt['files'], dict), 'invalid-receipt')
        except (OSError, ValueError, cv.Refused):
            return [self.resource('receipt', 'conflict', 'adopt', [], {'reason': 'invalid-receipt'})]
        result = []
        for k in ('ssh_key', 'known_hosts', 'api_config'):
            try:
                f = self.check_chain(p['access'][k]); s = f.stat()
                require(stat.S_ISREG(s.st_mode) and s.st_uid == os.geteuid(), 'credential-owner-or-type')
                require(not (s.st_mode & 0o022) if k == 'known_hosts' else stat.S_IMODE(s.st_mode) == 0o600, 'credential-mode')
                result.append(self.resource('access:' + k, 'conform', 'adopt', [], {'uid': s.st_uid, 'gid': s.st_gid, 'mode': stat.S_IMODE(s.st_mode)}))
            except FileNotFoundError:
                result.append(self.resource('access:' + k, 'unknown', 'adopt', [], {'reason': 'credential-not-prepared'}))
            except (OSError, cv.Refused):
                result.append(self.resource('access:' + k, 'unknown', 'adopt', [], {'reason': 'credential-metadata-unverified'}))
        try:
            base = self.check_chain(root)
            if base.exists() and list(base.glob('.stage-' + p['project'] + '-*')):
                return [self.resource('staging', 'conflict', 'adopt', [], {'reason': 'clone-staging-needs-reconciliation'})]
            if base.exists() and not receipt and p['workspace']['adoption'] == 'new' and not owned_creation:
                return [self.resource('root', 'conflict', 'adopt', [], {'reason': 'new-root-already-present-without-receipt'})]
        except cv.Refused:
            return [self.resource('staging', 'conflict', 'adopt', [], {'reason': 'workspace-path-conflict'})]
        except OSError:
            return [self.resource('staging', 'unknown', 'adopt', [], {'reason': 'metadata-unreadable'})]
        for value in sorted(dirs, key=lambda x: (len(Path(x).parts), x)):
            deps = [] if value == root else ['dir:' + str(PurePosixPath(value).parent)]
            result.append(self.observe_file('dir:' + value, value, None, 0o700, deps, receipt))
        checkouts = [p['workspace']['checkout']] + [p['workspace']['checkout'] + '.' + v for v in p['variants']]
        for checkout in checkouts:
            start = len(result)
            ident = 'git:' + checkout
            try:
                f = self.check_chain(checkout)
                if not f.exists():
                    require(p['workspace']['adoption'] == 'new', 'adoption-checkout-absent')
                    state, evidence = 'absent', {'present': False}
                else:
                    require(p['workspace']['adoption'] == 'existing' or bool(receipt) or owned_creation, 'new-checkout-already-present-without-receipt')
                    origin = self.git(checkout, 'remote', 'get-url', 'origin')
                    require(origin == p['origin'], 'checkout-origin-conflict')
                    state, evidence = 'conform', {'origin_matches': True, 'head': self.git(checkout, 'rev-parse', 'HEAD')}
                result.append(self.resource(ident, state, 'install', ['dir:' + root], evidence))
                expected = shlex.join(ssh_command(p['access']))
                if state == 'absent':
                    config, state = None, 'absent'
                else:
                    config = self.git(checkout, 'config', '--local', '--get-regexp', '^core\\.sshcommand$') if self.has_ssh_config(checkout) else None
                    config = config.split(' ', 1)[1] if config else None
                    # Un réglage existant différent est un conflit, pas une prise de contrôle.
                    require(config is None or config == expected, 'foreign-git-ssh-command')
                    state = 'conform' if config == expected else 'configuration-different'
                result.append(self.resource('ssh:' + checkout, state, 'configure', [ident], {'configured': config == expected}))
                wanted = p.get('git_identity')
                if wanted:
                    if state == 'absent':
                        found, state = None, 'absent'
                    else:
                        found = self.git_identity(checkout)
                        # Une identité locale différente appartient à quelqu'un : conflit, jamais écrasée.
                        require(all(found[k] in (None, wanted[k]) for k in ('name', 'email')), 'foreign-git-identity')
                        state = 'conform' if found == wanted else 'configuration-different'
                    result.append(self.resource('identity:' + checkout, state, 'configure', [ident], {'configured': found == wanted}))
            except cv.Refused as e:
                result = result[:start]
                result.append(self.resource(ident, 'conflict', 'adopt', ['dir:' + root], {'reason': str(e)}))
            except OSError:
                result = result[:start]
                result.append(self.resource(ident, 'unknown', 'adopt', ['dir:' + root], {'reason': 'metadata-unreadable'}))
        if p['runtime'] and p['runtime']['engine'] == 'pi':
            profile = p['runtime']['profile']
            try:
                data, evidence = self.profile_settings(p)
                state = 'conform' if evidence.get('base_configured') else 'configuration-different'
                result.append(self.resource('profile-base', state, 'configure', ['dir:' + profile], evidence))
            except (OSError, ValueError, cv.Refused):
                result.append(self.resource('profile-base', 'conflict', 'adopt', ['dir:' + profile], {'reason': 'profile-settings-unreadable-or-foreign'}))
        if p['runtime'] and p['runtime']['engine'] == 'hermes' and p['runtime']['role'] == 'development-cli':
            profile = p['runtime']['profile']
            try:
                parent = self.check_chain(profile)
                f = parent / 'skills'
                if not f.exists() and not f.is_symlink():
                    state = 'absent'
                else:
                    require(f.is_symlink() and f.lstat().st_uid == os.geteuid() and os.readlink(f) == p['runtime']['resources']['skills'], 'foreign-hermes-skills')
                    state = 'conform'
                result.append(self.resource('hermes-skills', state, 'configure', ['dir:' + profile], {'configured': state == 'conform'}))
            except (OSError, cv.Refused):
                result.append(self.resource('hermes-skills', 'conflict', 'adopt', ['dir:' + profile], {'reason': 'foreign-hermes-skills'}))
        for value, (body, mode) in sorted(files.items()):
            result.append(self.observe_file('file:' + value, value, body, mode, ['dir:' + str(PurePosixPath(value).parent)], receipt))
        expected_receipt = json.dumps({'project': p['project'], 'files': {k: sha(v[0].encode()) for k, v in files.items()}}, sort_keys=True) + '\n'
        self.receipt_body = expected_receipt
        result.append(self.observe_file('receipt', receipt_path, expected_receipt, 0o600,
                                        [r['id'] for r in result], receipt, receipt_file=True))
        return result

    def profile_settings(self, p):
        f = self.check_chain(p['runtime']['profile'] + '/settings.json')
        if not f.exists():
            return {}, {'present': False, 'base_configured': False}
        s = f.stat()
        require(f.is_file() and s.st_uid == os.geteuid() and stat.S_IMODE(s.st_mode) == 0o600 and s.st_size <= 1048576, 'foreign-profile-settings')
        data = json.loads(f.read_text())
        require(isinstance(data, dict) and isinstance(data.get('packages', []), list), 'invalid-profile-settings')
        return data, {'uid': s.st_uid, 'gid': s.st_gid, 'mode': stat.S_IMODE(s.st_mode), 'base_configured': '/opt/infra/pi/current/base' in data.get('packages', [])}

    def git_identity(self, checkout):
        out = run(['git', '-c', 'core.fsmonitor=false', '-C', str(self.physical(checkout)), 'config', '--local', '--list']).decode()
        values = {}
        for line in out.splitlines():
            key, _, value = line.partition('=')
            if key in ('user.name', 'user.email'):
                require(key[5:] not in values, 'ambiguous-git-identity')
                values[key[5:]] = value
        return {'name': values.get('name'), 'email': values.get('email')}

    def has_ssh_config(self, checkout):
        out = run(['git', '-c', 'core.fsmonitor=false', '-C', str(self.physical(checkout)), 'config', '--local', '--list']).decode()
        return any(x.startswith('core.sshcommand=') for x in out.splitlines())

    @staticmethod
    def resource(ident, state, action, deps, evidence):
        return {'id': ident, 'state': state, 'requires': deps, 'action': action,
                'observed': evidence, 'effects': [] if state == 'conform' else [action + ':' + ident]}

    def observe_file(self, ident, value, body, mode, deps, receipt, receipt_file=False):
        try:
            f = self.check_chain(value)
            if not f.exists():
                state, evidence = 'absent', {'present': False}
            else:
                s = f.lstat()
                require(s.st_uid == os.geteuid(), 'foreign-owner')
                require(stat.S_ISDIR(s.st_mode) if body is None else stat.S_ISREG(s.st_mode), 'unexpected-file-type')
                content = sha(f.read_bytes()) if body is not None else None
                if body is not None and not receipt_file and content != sha(body.encode()):
                    require(receipt.get('files', {}).get(value) == content, 'foreign-or-altered-file')
                state = 'conform' if stat.S_IMODE(s.st_mode) == mode and (body is None or content == sha(body.encode())) else 'configuration-different'
                evidence = {'uid': s.st_uid, 'gid': s.st_gid, 'mode': stat.S_IMODE(s.st_mode), 'sha256': content}
            return self.resource(ident, state, 'configure' if body is not None else 'install', deps, evidence)
        except cv.Refused as e:
            return self.resource(ident, 'conflict', 'adopt', deps, {'reason': str(e)})
        except OSError:
            return self.resource(ident, 'unknown', 'adopt', deps, {'reason': 'metadata-unreadable'})

    def plan(self, p, source):
        journal = cv.Journal(self.check_chain('/var/lib/infra/host-capabilities/workspaces/' + p['project']))
        return cv.plan(p['host'], p, self.resources(p), source, journal.head(), capability='workspace')

    def atomic_write(self, value, body, mode):
        f = self.check_chain(value)
        fd, tmp = tempfile.mkstemp(prefix='.infra-', dir=f.parent)
        try:
            with os.fdopen(fd, 'wb') as handle:
                os.fchmod(handle.fileno(), mode)
                handle.write(body.encode()); handle.flush(); os.fsync(handle.fileno())
            os.replace(tmp, f)
        finally:
            Path(tmp).unlink(missing_ok=True)

    def apply(self, p, source, approved):
        cv.valid_plan(approved)
        lock = self.check_chain('/var/lib/infra/host-capabilities/.lock')
        lock.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        require(not lock.is_symlink(), 'lock-symlink')
        with lock.open('a') as handle:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
            fresh = self.plan(p, source)
            require(fresh['sha256'] == approved['sha256'], 'stale-observed-plan')
            require(not fresh['blocked'], 'blocked-observation')
            if not fresh['operations']:
                if fresh['requires_reconciliation']:
                    cv.Journal(self.check_chain('/var/lib/infra/host-capabilities/workspaces/' + p['project'])).record(uuid.uuid4().hex, 'reconciled', fresh['sha256'])
                return cv.result(fresh, 'unchanged')
            journal = cv.Journal(self.check_chain('/var/lib/infra/host-capabilities/workspaces/' + p['project']))
            run_id, completed = uuid.uuid4().hex, []
            dirs, files = layout(p)
            initial = {r['id']: r for r in fresh['resources']}
            journal.record(run_id, 'started', fresh['sha256'])
            try:
                for op in fresh['operations']:
                    ident = op['id']
                    current = {r['id']: r for r in self.resources(p, owned_creation=True)}
                    require(ident in current and current[ident]['state'] not in ('conflict', 'unknown') and
                            current[ident]['observed'] == initial[ident]['observed'], 'operation-state-changed')
                    require(all(current.get(dep, {}).get('state') == 'conform' for dep in initial[ident]['requires']), 'operation-prerequisite-not-conform')
                    journal.record(run_id, 'started', fresh['sha256'], 'r' + sha(ident.encode())[:24])
                    if ident.startswith('dir:'):
                        value = ident[4:]; f = self.check_chain(value)
                        f.mkdir(mode=0o700, exist_ok=initial[ident]['state'] != 'absent'); f.chmod(0o700)
                    elif ident.startswith('git:'):
                        value = ident[4:]; f = self.check_chain(value)
                        require(not f.exists(), 'checkout-created-concurrently')
                        stage = f.parent / ('.stage-' + p['project'] + '-' + uuid.uuid4().hex)
                        run(['git', '-c', 'core.sshCommand=' + shlex.join(ssh_command(p['access'])),
                             'clone', '--no-hardlinks', '--', p['origin'], str(stage)], timeout=600)
                        require(not f.exists(), 'checkout-created-concurrently')
                        stage.rename(f)
                    elif ident.startswith('ssh:'):
                        self.git(ident[4:], 'config', '--local', 'core.sshCommand', shlex.join(ssh_command(p['access'])))
                    elif ident.startswith('identity:'):
                        for k in ('name', 'email'):
                            self.git(ident[9:], 'config', '--local', 'user.' + k, p['git_identity'][k])
                    elif ident == 'hermes-skills':
                        (self.check_chain(p['runtime']['profile']) / 'skills').symlink_to(p['runtime']['resources']['skills'])
                    elif ident == 'profile-base':
                        data, _ = self.profile_settings(p)
                        data['packages'] = [*data.get('packages', []), '/opt/infra/pi/current/base']
                        self.atomic_write(p['runtime']['profile'] + '/settings.json', json.dumps(data, indent=2) + '\n', 0o600)
                    elif ident.startswith('file:'):
                        value = ident[5:]; body, mode = files[value]
                        self.atomic_write(value, body, mode)
                    elif ident == 'receipt':
                        self.atomic_write(p['workspace']['root'] + '/.infra-workspace.json', self.receipt_body, 0o600)
                    else:
                        raise cv.Refused('unknown-operation')
                    verified = {r['id']: r for r in self.resources(p, owned_creation=True)}
                    require(verified.get(ident, {}).get('state') == 'conform', 'operation-unconfirmed')
                    completed.append(ident)
                    journal.record(run_id, 'confirmed', fresh['sha256'], 'r' + sha(ident.encode())[:24])
                require(all(r['state'] == 'conform' for r in self.resources(p)), 'postflight-not-conform')
                journal.record(run_id, 'finished', fresh['sha256'])
                return cv.result(fresh, 'changed', len(completed), completed)
            except (OSError, cv.Refused):
                return cv.result(fresh, 'partial', len(completed), completed, 'apply-interrupted-observe-again')


def wire(message):
    require(socket.gethostname() == message['host'] and os.geteuid() == 0 and sys.platform == 'linux', 'target-host-or-owner-mismatch')
    require(sys.version_info >= (3, 9), 'python-3-9-required')
    os_release = Path('/etc/os-release').read_text().splitlines()
    require(any(line in ('ID=debian', 'ID=ubuntu', 'ID="debian"', 'ID="ubuntu"') for line in os_release), 'unsupported-workspace-os')
    p = message['desired']
    require(p['host'] == message['host'], 'desired-host-mismatch')
    import signal
    def timeout(signum, frame):
        raise cv.Refused('controller-timeout')
    signal.signal(signal.SIGALRM, timeout)
    signal.alarm(840)
    target = Target()
    if message['phase'] == 'access-check':
        return module('access').inspect(p)
    if message['phase'] == 'backup':
        return module('backup').snapshot(p)
    if message['phase'] == 'backup-reconcile':
        return module('backup').reconcile_snapshot(p, message['snapshot'])
    if message['phase'] == 'restore-check':
        return module('backup').restore_check(p, message['snapshot'])
    if message['phase'] in ('terminal-plan', 'terminal-start'):
        terminal = module('terminal')
        return terminal.access_plan(p, message.get('variant', '')) if message['phase'] == 'terminal-plan' else terminal.ensure(p, message['source'], message.get('variant', ''))
    if message['phase'] == 'plan':
        return target.plan(p, message['source'])
    require(message['phase'] == 'apply', 'unknown-phase')
    return target.apply(p, message['source'], message['approved'])


def controller(root, host, project, phase, approved=None, *, snapshot=None, variant=''):
    from fleet import fleet
    hosts, agents, _, _ = fleet(root)
    require(host in hosts and hosts[host]['inventory']['metadata']['lifecycle'] == 'active', 'inactive-target')
    require(hosts[host]['inventory']['spec']['os']['distribution'] in ('debian', 'ubuntu'), 'unsupported-workspace-os')
    values = declarations(host, hosts, agents)
    found = [p for p in values if p['project'] == project]
    require(len(found) == 1, 'workspace-not-declared')
    # Pin TUIOS unique, joint sous tuios-release.json, lu par terminal.py sur la cible
    # et compté dans l'empreinte source.
    local = {n: HERE / n for n in ('workspace.py', 'convergence.py', 'agent-contract.py', 'access.py', 'backup.py', 'terminal.py')}
    local['tuios-release.json'] = HERE.parent / 'tuios/release.json'
    files = {n: f.read_text() for n, f in local.items()}
    graph = {**files, 'fleet.py': (HERE / 'fleet.py').read_text()}
    for n in ('agent-v1.schema.json', 'capabilities-v1.schema.json', 'convergence-v1.schema.json'):
        graph[n] = (root / 'schemas/remote-workspace' / n).read_text()
    source = cv.digest(graph)
    message = {'host': host, 'desired': found[0], 'phase': phase, 'source': source, 'files': files, 'approved': approved, 'snapshot': snapshot, 'variant': variant}
    if approved:
        require(approved['source_sha256'] == source and approved['desired'] == found[0], 'source-or-declaration-drift')
    # Pas d'agent du Mac, sudo ou commande provenant du YAML. Le bundle est construit
    # hors verrou, puis le même verrou host que Pi est pris sur la cible.
    bootstrap = """import json,sys,tempfile,pathlib,re
m=json.load(sys.stdin)
t=tempfile.TemporaryDirectory(prefix='infra-workspace-')
p=pathlib.Path(t.name)
for n,v in m['files'].items(): (p/n).write_text(v)
sys.path.insert(0,str(p))
import workspace
try:
    value=workspace.wire(m)
except Exception as error:
    code=str(error) if isinstance(error, workspace.cv.Refused) and re.fullmatch('[a-z][a-z0-9-]{0,120}',str(error)) else type(error).__name__
    value={'kind':'Diagnostic','state':'unknown','code':code}
print(json.dumps(value))
"""
    argv = ['ssh', '-o', 'BatchMode=yes', '-o', 'ForwardAgent=no', '-o', 'ConnectTimeout=10',
            '-o', 'StrictHostKeyChecking=yes', 'root@' + host, 'python3', '-c', shlex.quote(bootstrap)]
    # Rerelecture juste avant transport : pas de graph de code ni de déclaration périmés.
    require(all(local[n].read_text() == content for n, content in files.items()), 'source-drift-before-transport')
    require((HERE / 'fleet.py').read_text() == graph['fleet.py'], 'controller-drift-before-transport')
    for n in ('agent-v1.schema.json', 'capabilities-v1.schema.json', 'convergence-v1.schema.json'):
        require((root / 'schemas/remote-workspace' / n).read_text() == graph[n], 'schema-drift-before-transport')
    current_hosts, current_agents, _, _ = fleet(root)
    require([q for q in declarations(host, current_hosts, current_agents) if q['project'] == project] == found, 'declaration-drift-before-transport')
    try:
        reply = subprocess.run(argv, input=json.dumps(message), text=True, capture_output=True, timeout=900)
        require(reply.returncode == 0, 'remote-workspace-refused')
        data = json.loads(reply.stdout)
        if data.get('kind') == 'Diagnostic':
            require(False, 'remote-' + data['code'])
        return data
    except cv.Refused:
        raise
    except (OSError, ValueError, subprocess.TimeoutExpired):
        raise cv.Refused('transport-or-control-failed') from None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', choices=['plan', 'apply', 'access-check', 'backup', 'backup-reconcile', 'restore-check', 'terminal-plan', 'terminal-start', 'attach'])
    parser.add_argument('host'); parser.add_argument('project')
    parser.add_argument('--plan-file', type=Path)
    parser.add_argument('--plan-sha256')
    parser.add_argument('--snapshot')
    parser.add_argument('--variant', default='')
    options = parser.parse_args()
    try:
        approved = None
        if options.phase == 'apply':
            require(options.plan_file and options.plan_sha256, 'approved-plan-required')
            approved = json.loads(options.plan_file.read_text()); cv.valid_plan(approved)
            require(approved['sha256'] == options.plan_sha256, 'approval-digest-mismatch')
        if options.phase == 'attach':
            require(sys.stdin.isatty() and sys.stdout.isatty(), 'interactive-terminal-required')
            value = controller(HERE.parents[1], options.host, options.project, 'terminal-plan', variant=options.variant)
            return subprocess.run(value['mac_argv']).returncode
        print(json.dumps(controller(HERE.parents[1], options.host, options.project, options.phase, approved, snapshot=options.snapshot, variant=options.variant), indent=2))
        return 0
    except cv.Refused as error:
        import re
        code = str(error) if re.fullmatch(r'[a-z][a-z0-9-]{0,128}', str(error)) else 'workspace-refused'
        print(json.dumps({'state': 'refused', 'code': code}), file=sys.stderr)
        return 2
    except (OSError, ValueError, KeyError, TypeError):
        print('Workspace refusé ; vérifier déclaration, preuves et plan approuvé.', file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())

#!/usr/bin/env python3
"""Recette destructive EXCLUSIVEMENT dans ws862-lab, CT jetable détenu pour #862.

prepare crée deux dépôts/comptes fictifs dans Gitea LOOPBACK déjà installé.
verify teste Git/API, Restic et TUIOS ; aucune inférence et aucun Telegram.
Les secrets de fixture restent dans le CT, hors stdout/argv/Git.
"""
import argparse
import base64
import copy
import json
import os
from pathlib import Path
import secrets
import shutil
import socket
import stat
import subprocess
import sys
import urllib.error
import urllib.request

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'ops/remote-workspace'))
import workspace as w
import access
import backup
import terminal
import convergence as cv

BASE = Path('/root/ws862-tests/runtime')
ORIGIN = 'http://127.0.0.1:3000'


def api(method, endpoint, payload=None, *, credential, expect=(200, 201, 204)):
    if 'token' in credential:
        auth = 'token ' + credential['token']
    else:
        auth = 'Basic ' + base64.b64encode((credential['user'] + ':' + credential['password']).encode()).decode()
    req = urllib.request.Request(ORIGIN + '/api/v1' + endpoint, method=method,
        data=json.dumps(payload).encode() if payload is not None else None,
        headers={'Authorization': auth, 'Content-Type': 'application/json'})
    try:
        with urllib.request.build_opener(urllib.request.ProxyHandler({}), access.NoRedirect()).open(req, timeout=30) as r:
            status = r.status; raw = r.read()
    except urllib.error.HTTPError as e:
        status = e.code; raw = b''
    w.require(status in expect, 'fixture-api-unexpected-status-' + str(status))
    return json.loads(raw) if raw else {'status': status}


def save(path, value):
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, 'w') as handle:
        handle.write(json.dumps(value) + '\n')


def fixture(destination):
    import fleet
    destination = destination.resolve()
    w.require(not destination.exists() and not destination.is_relative_to(ROOT), 'fresh-external-fixture-root-required')
    destination.mkdir(parents=True, mode=0o700)
    shutil.copytree(ROOT / 'schemas/remote-workspace', destination / 'schemas/remote-workspace')
    ops = destination / 'ops/remote-workspace'; ops.mkdir(parents=True)
    for name in ('catalogue.json', 'shared-groups.json'):
        shutil.copy(ROOT / 'ops/remote-workspace' / name, ops / name)
    host = destination / 'hosts/ws862-lab'; (host / 'agents').mkdir(parents=True)
    (host / 'inventory.yaml').write_text(json.dumps({'metadata': {'name': 'ws862-lab', 'lifecycle': 'active', 'description': 'Disposable integration fixture'},
        'spec': {'os': {'distribution': 'debian'}, 'workloads': [{'name': 'dev'}]}}))
    (host / 'capabilities.yaml').write_text(json.dumps(fleet.load(ROOT / 'ops/remote-workspace/examples/workspaces.yaml')))
    (host / 'agents/beta-agent.yaml').write_text(json.dumps(fleet.load(ROOT / 'ops/remote-workspace/examples/beta-agent.yaml')))
    contract = host / 'services/dev/backup.json'; contract.parent.mkdir(parents=True); contract.write_text('{}')
    hosts, agents, _, _ = fleet.fleet(destination)
    values = w.declarations('ws862-lab', hosts, agents)
    definitions = destination / 'definitions.json'; definitions.write_text(json.dumps(values, indent=2))
    return {'fixture_root': str(destination), 'definitions': str(definitions), 'host': 'ws862-lab', 'production_effects': []}


def prepare(definitions):
    w.require(not BASE.exists(), 'fixture-already-started-inspect-before-retry')
    w.require({p['project'] for p in definitions} == {'alpha', 'beta'}, 'fixture-project-boundary')
    for p in definitions:
        w.require(p['host'] == 'ws862-lab' and p['origin'] == 'gitea@127.0.0.1:lab-admin/' + p['project'] + '.git', 'fixture-remote-boundary')
        w.require(not Path(p['workspace']['root']).exists(), 'fixture-workspace-already-present')
    BASE.mkdir(mode=0o700)
    admin = json.loads(access.private_file('/root/ws862-tests/bootstrap-credential.json'))
    controls = {}
    for p in definitions:
        name = p['project']; bot = name + '-bot'; password = secrets.token_urlsafe(32)
        api('POST', '/admin/users', {'username': bot, 'email': bot + '@example.invalid', 'password': password,
            'must_change_password': False, 'restricted': True}, credential=admin)
        repo = api('POST', '/user/repos', {'name': name, 'private': True, 'auto_init': True,
            'default_branch': 'main', 'description': 'Disposable infra 862 integration fixture'}, credential=admin)
        api('PUT', '/repos/lab-admin/' + name + '/collaborators/' + bot,
            {'permission': 'write'}, credential=admin)
        identity = {'user': bot, 'password': password}
        scopes = ['read:repository', 'write:issue' if name == 'alpha' else 'read:issue']
        token = api('POST', '/users/' + bot + '/tokens', {'name': 'fixture-' + name, 'scopes': scopes}, credential=identity)
        key = Path(p['access']['ssh_key']); key.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        w.run(['ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-f', str(key)])
        deploy = api('POST', '/repos/lab-admin/' + name + '/keys', {'title': 'fixture-' + name,
            'key': key.with_suffix(key.suffix + '.pub').read_text(), 'read_only': name != 'alpha'}, credential=admin)
        known = Path(p['access']['known_hosts'])
        if not known.exists():
            known.write_bytes(w.run(['ssh-keyscan', '-p', '2222', '127.0.0.1'])); known.chmod(0o600)
        save(Path(p['access']['api_config']), {'logins': [{'name': 'Pi-Issues', 'url': ORIGIN, 'token': token['sha1']}]})
        password_file = Path(p['backup']['password_file']); password_file.write_text(secrets.token_urlsafe(48)); password_file.chmod(0o600)
        Path(p['backup']['repository']).parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        Path(p['backup']['state']).mkdir(parents=True, mode=0o700)
        w.run(['restic', '--no-cache', 'init'], env={'RESTIC_REPOSITORY': p['backup']['repository'], 'RESTIC_PASSWORD_FILE': str(password_file)})
        controls[name] = {'bot': identity, 'token_id': token['id'], 'deploy_id': deploy['id'], 'repo_id': repo['id']}
    save(BASE / 'controls.json', controls); save(BASE / 'definitions.json', definitions)
    return {'phase': 'prepared', 'repositories': ['alpha', 'beta'], 'api_bind': 'loopback',
            'separate_git_and_api_credentials': True, 'secrets_disclosed': False}


def verify(resume=False):
    definitions = json.loads(access.private_file(str(BASE / 'definitions.json')))
    controls = json.loads(access.private_file(str(BASE / 'controls.json')))
    admin = json.loads(access.private_file('/root/ws862-tests/bootstrap-credential.json'))
    result = {'host': 'ws862-lab', 'git_api': {}, 'backup': {}, 'terminal': {}}
    # Un Mac et son agent sont délibérément indisponibles ; les modules nettoient
    # l'environnement au lieu de reprendre cet état hérité.
    os.environ['SSH_AUTH_SOCK'] = '/nonexistent/mac-agent'
    os.environ['GITEA_TOKEN'] = 'invalid-environment-canary'
    for p in definitions:
        name = p['project']; checkout = Path(p['workspace']['checkout'])
        w.require(all(r['state'] == 'conform' for r in w.Target().resources(p)), 'fixture-workspace-not-conform')
        proof = access.inspect(p)
        w.require(proof['git']['state'] == proof['api']['state'] == 'verified', 'fixture-access-proof')
        api_credential = {'token': json.loads(access.private_file(p['access']['api_config']))['logins'][0]['token']}
        other = 'beta' if name == 'alpha' else 'alpha'
        api('GET', '/repos/lab-admin/' + other, credential=api_credential, expect=(403, 404))
        api('PATCH', '/repos/lab-admin/' + name, {'description': 'scope must refuse this'}, credential=api_credential, expect=(403,))
        denied = False
        try:
            w.run(['git', '-c', 'core.sshCommand=' + __import__('shlex').join(w.ssh_command(p['access'])),
                   'ls-remote', '--exit-code', '--', 'gitea@127.0.0.1:lab-admin/' + other + '.git', 'HEAD'], timeout=30)
        except cv.Refused:
            denied = True
        w.require(denied, 'cross-project-git-not-denied')
        if name == 'alpha':
            if resume:
                issues = api('GET', '/repos/lab-admin/alpha/issues?state=all&limit=50', credential=api_credential)
                matching = [i for i in issues if i['title'] == 'Disposable 862 proof']
                w.require(len(matching) == 1, 'resume-issue-state-ambiguous')
            else:
                issue = api('POST', '/repos/lab-admin/alpha/issues', {'title': 'Disposable 862 proof',
                    'body': 'Fictional integration case; no personal data.'}, credential=api_credential)
                w.require(issue['number'] > 0, 'issue-create-unconfirmed')
            # Les actions métier/services et les permissions d'administration ne sont jamais sondées.
            (checkout / 'README.md').write_text('modified tracked file\n')
            (checkout / 'untracked.txt').write_text('durable uncommitted work\n')
            (checkout / '.env').write_text('SYNTHETIC_SECRET_MUST_BE_EXCLUDED')
            (checkout / 'node_modules').mkdir(exist_ok=resume); (checkout / 'node_modules/dependency').write_text('excluded')
            if resume:
                w.require((checkout / 'link').is_symlink() and os.readlink(checkout / 'link') == 'untracked.txt', 'resume-link-state-mismatch')
                proof_ref = w.run(['git', '-C', str(checkout), 'ls-remote', 'origin', 'refs/heads/fixture-proof'])
                head = w.run(['git', '-C', str(checkout), 'rev-parse', 'HEAD']).strip()
                w.require(proof_ref.startswith(head + b'\t'), 'resume-push-not-proven')
            else:
                (checkout / 'link').symlink_to('untracked.txt')
                push = w.run(['git', '-c', 'core.fsmonitor=false', '-C', str(checkout), 'push', 'origin', 'HEAD:refs/heads/fixture-proof'], timeout=60)
                w.require(isinstance(push, bytes), 'git-push-unconfirmed')
        else:
            api('POST', '/repos/lab-admin/beta/issues', {'title': 'must be refused'}, credential=api_credential, expect=(403,))
            profile = Path(p['runtime']['profile'])
            (profile / 'auth.json').write_text('SYNTHETIC_AUTH_MUST_BE_EXCLUDED')
            (profile / 'auth.json').chmod(0o600)
            (Path(p['workspace']['root']) / 'sessions/main/history.jsonl').write_text('{"synthetic":"session preservation"}\n')
        receipts = list(Path(p['backup']['state']).glob('snapshot-*.json')) if resume else []
        if receipts:
            w.require(len(receipts) == 1, 'resume-snapshot-state-ambiguous')
            snapshot = json.loads(access.private_file(str(receipts[0])))
        else:
            snapshot = backup.snapshot(p)
        restored = backup.restore_check(p, snapshot['snapshot'])
        w.require(restored['verified'], 'restore-not-verified')
        restored_root = Path(restored['restore'])
        for f in restored_root.rglob('*'):
            if f.is_file() and not f.is_symlink():
                w.require(b'SYNTHETIC_SECRET_MUST_BE_EXCLUDED' not in f.read_bytes() and b'SYNTHETIC_AUTH_MUST_BE_EXCLUDED' not in f.read_bytes(), 'restored-secret-canary')
        result['git_api'][name] = {'read_verified': True, 'cross_project_denied': True,
            'api_repository_write_denied': True, 'issue_write': name == 'alpha', 'mac_agent': False}
        result['backup'][name] = restored
    alpha = next(p for p in definitions if p['project'] == 'alpha')
    first = terminal.ensure(alpha, 'c' * 64)
    second = terminal.ensure(alpha, 'c' * 64)
    variant = terminal.ensure(alpha, 'c' * 64, 'review')
    w.require(first['id'] == second['id'] and second['state'] == 'reused' and first['id'] != variant['id'], 'duplicate-session')
    result['terminal'] = {'main_id': first['id'], 'variant_id': variant['id'], 'reuse_verified': True, 'daemon_restart': False}
    # Révocation ciblée des identités fictives ; une observation refusée reste unknown.
    for p in definitions:
        name = p['project']; control = controls[name]
        api('DELETE', '/repos/lab-admin/' + name + '/keys/' + str(control['deploy_id']), credential=admin)
        api('DELETE', '/users/' + control['bot']['user'] + '/tokens/' + str(control['token_id']), credential=control['bot'])
        proof = access.inspect(p)
        w.require(proof['git']['state'] == proof['api']['state'] == 'unknown', 'revocation-not-effective')
        result['git_api'][name]['revocation_verified'] = True
    save(BASE / 'verification.json', result)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('phase', choices=['fixture', 'prepare', 'verify']); parser.add_argument('--definitions-file', type=Path)
    parser.add_argument('--fixture-root', type=Path)
    parser.add_argument('--resume', action='store_true', help='reprise explicite après observation des effets ; aucun nouveau push/issue alpha')
    parser.add_argument('--apply', action='store_true'); args = parser.parse_args()
    if not args.apply:
        print(json.dumps({'dry_run': True, 'target': 'ws862-lab', 'phase': args.phase})); return
    os.umask(0o077)
    if args.phase == 'fixture':
        w.require(args.fixture_root is not None, 'fixture-root-required')
        print(json.dumps(fixture(args.fixture_root), indent=2)); return
    w.require(socket.gethostname() == 'ws862-lab' and os.geteuid() == 0, 'disposable-lab-only')
    try:
        if args.phase == 'prepare':
            w.require(args.definitions_file is not None, 'fixture-definitions-required')
            value = prepare(json.loads(args.definitions_file.read_text()))
        else:
            value = verify(args.resume)
        print(json.dumps(value, indent=2))
    except Exception as error:
        # Ni message HTTP/CLI brut, ni locals, ni credential dans le résultat.
        code = str(error) if isinstance(error, cv.Refused) else type(error).__name__
        print(json.dumps({'phase': args.phase, 'state': 'failed', 'code': code})); sys.exit(2)


if __name__ == '__main__':
    main()

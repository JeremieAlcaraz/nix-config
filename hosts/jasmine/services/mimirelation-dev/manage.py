#!/usr/bin/env python3
"""infra#854: fixed Jasmine remote development pilot; offline dry-run by default."""
import argparse
import hashlib
import io
import json
from pathlib import Path
import shlex
import subprocess
import tarfile
import tempfile

HERE = Path(__file__).resolve().parent
C = json.loads((HERE / 'pilot.json').read_text())
# Pin TUIOS unique de l'infra (version, commit, empreinte du binaire Linux).
TUIOS = json.loads((HERE.parents[3] / 'ops/tuios/release.json').read_text())['tuios']
ROOT = '/srv/mimirelation-dev'
HOST = 'root@host.tailnet.example'
DECL = '/opt/infra/mimirelation-dev/declaration'
assert C['root'] == ROOT and C['host'] == HOST and C['ctid'] == 157
FILES = ['pilot.json', 'package.json', 'package-lock.json', 'install.py', 'launch.sh',
         'settings.json', 'models.json', 'context.md', 'starship.toml', 'shell.bash',
         'tuios-link.sh', 'skills.json', 'dev-shell.json', 'experiment/context.md']
SHELL_MANAGER = HERE.parents[3] / 'ops/dev-shell/manage.py'


def run(args, **kw):
    return subprocess.run(args, check=True, **kw)


def remote(*args, capture=False, payload=None, forward=False):
    command = ['tailscale', 'ssh', HOST, shlex.join(args)]
    if forward:
        command = ['ssh', '-A', HOST, shlex.join(args)]
    return run(command, input=payload, stdout=subprocess.PIPE if capture else None,
               stderr=subprocess.STDOUT if capture else None)


def text(*args, **kw):
    return remote(*args, capture=True, **kw).stdout.decode().strip()


def python(code):
    return remote('python3', '-', capture=True, payload=code.encode()).stdout.decode().strip()


def apply(source):
    raise SystemExit('Legacy bootstrap retired after infra#858: use harmonize/manage.py for the existing workspace; never reinstall an active runtime implicitly.')
    assert TUIOS['version'] in run(['tuios', '--version'], capture_output=True, text=True).stdout
    archive = io.BytesIO()
    with tarfile.open(fileobj=archive, mode='w') as tar:
        for name in FILES:
            tar.add(HERE / name, arcname=name)
    remote('install', '-d', '-m', '0700', DECL)
    remote('tar', '-xf', '-', '--no-same-owner', '-C', DECL, payload=archive.getvalue())
    remote('python3', DECL + '/install.py')
    exists = python("from pathlib import Path\nprint(Path('/srv/mimirelation-dev/mimirelation/.git').is_dir())")
    if exists == 'False':
        commit = run(['git', '-C', str(source), 'rev-parse', 'main'], capture_output=True, text=True).stdout.strip()
        assert commit == C['seed_commit'], 'Local main differs from declared seed'
        assert not run(['git', '-C', str(source), 'status', '--porcelain'], capture_output=True, text=True).stdout, 'Local source has uncommitted changes; review before seeding'
        with tempfile.TemporaryDirectory(prefix='jasmine-pi-seed-') as temp:
            bundle = Path(temp) / 'source.bundle'
            run(['git', '-C', str(source), 'bundle', 'create', str(bundle), 'refs/heads/main'])
            remote('dd', 'of=' + ROOT + '/source.bundle', 'status=none', payload=bundle.read_bytes())
        remote('git', 'clone', '--branch', 'main', ROOT + '/source.bundle', ROOT + '/mimirelation')
        remote('git', '-C', ROOT + '/mimirelation', 'remote', 'set-url', 'origin', C['source_remote'])
        for key in ['user.name', 'user.email']:
            value = run(['git', '-C', str(source), 'config', '--get', key], capture_output=True, text=True).stdout.strip()
            assert value
            remote('git', '-C', ROOT + '/mimirelation', 'config', key, value)
    assert text('git', '-C', ROOT + '/mimirelation', 'remote', 'get-url', 'origin') == C['source_remote']
    # Only public host keys; private Git keys remain in the Mac's SSH agent.
    host_keys = run(['ssh-keygen', '-F', 'host.tailnet.example'], capture_output=True, text=True).stdout
    key_lines = [line for line in host_keys.splitlines() if line and not line.startswith('#')]
    assert key_lines, 'No locally verified Gitea SSH host key'
    python('from pathlib import Path\np=Path("/root/.ssh");p.mkdir(mode=0o700,exist_ok=True)\n'
           'f=p/"known_hosts"\ns=f.read_text() if f.exists() else ""\n'
           'keys=' + repr(key_lines) + '\n'
           'f.write_text(s+"".join(k+"\\n" for k in keys if k not in s.splitlines()))\nf.chmod(0o600)\n')
    remote('sh', '-c', 'cd /srv/mimirelation-dev/mimirelation && npm ci --ignore-scripts --no-audit --no-fund')
    sync_skills()
    connect()
    run(['python3', str(SHELL_MANAGER), 'jasmine', 'apply'])
    check()


def connect():
    # TUIOS disallows -L in ssh_options; forwarding belongs in a scoped SSH alias.
    ssh_dir = Path.home() / '.ssh'
    ssh_dir.mkdir(mode=0o700, exist_ok=True)
    target = ssh_dir / 'config'
    # Bind OpenSSH to host keys advertised by the authenticated Tailscale control plane.
    status = json.loads(run(['tailscale', 'status', '--json'], capture_output=True, text=True).stdout)
    peers = [p for p in status.get('Peer', {}).values() if p.get('DNSName', '').rstrip('.') == 'host.tailnet.example']
    assert len(peers) == 1
    public_keys = peers[0].get('sshHostKeys', [])
    assert public_keys and all(k.startswith(('ssh-ed25519 ', 'ssh-rsa ', 'ecdsa-sha2-nistp256 ')) for k in public_keys)
    known_hosts = ssh_dir / 'known_hosts'
    known = known_hosts.read_text() if known_hosts.exists() else ''
    existing = subprocess.run(['ssh-keygen', '-F', 'host.tailnet.example'], capture_output=True, text=True)
    lines = [s for s in existing.stdout.splitlines() if s and not s.startswith('#')]
    assert all(' '.join(s.split()[1:3]) in public_keys for s in lines), 'Existing Jasmine host key differs from Tailscale; review required'
    additions = ['host.tailnet.example ' + key for key in public_keys]
    known_hosts.write_text(known + ''.join(s + '\n' for s in additions if s not in known.splitlines()))
    known_hosts.chmod(0o600)
    content = target.read_text() if target.exists() else ''
    legacy = 'Include ' + str(HERE.parent / 'pi-dev/ssh-config') + '\n'
    if legacy in content.splitlines(keepends=True):
        assert content.count(legacy) == 1
        content = content.replace(legacy, '')
        target.write_text(content)
        target.chmod(0o600)
    include_path = str(HERE / 'ssh-config')
    line = 'Include ' + include_path + '\n'
    if line not in content.splitlines(keepends=True):
        assert 'Host mimirelation' not in content, 'Existing SSH alias requires review'
        target.write_text(line + content)
        target.chmod(0o600)
    # jasmine-tuios (ssh-config) porte le relais tuios-open du Mac.
    run(['tuios', 'hosts', 'add', 'jasmine', 'jasmine-tuios', '--repos-root', ROOT])
    # Official sync verifies release checksums. No existing daemon is restarted.
    run(['tuios', 'hosts', 'sync', 'jasmine', '--start', '--json'])
    run(['tuios', 'hosts', 'add', 'jasmine', 'jasmine-tuios', '--repos-root', ROOT,
         '--command', ROOT + '/tuios-link.sh'])


def check():
    names = ['launch.sh', 'context.md', 'pilot.json', 'starship.toml', 'shell.bash', 'tuios-link.sh', 'experiment/context.md']
    payload = {'config': C, 'pinned_tuios_sha256': TUIOS['linux_x86_64']['binary_sha256'], 'hashes': {name: hashlib.sha256((HERE / name).read_bytes()).hexdigest() for name in names},
               'profiles': {name: json.loads((HERE / name).read_text()) for name in ['settings.json', 'models.json']},
               'skills': json.loads((HERE / 'skills.json').read_text())}
    print(python((HERE / 'check.py').read_text() + '\nverify(' + repr(payload) + ')\n'))
    run(['tuios', 'hosts', 'test', 'jasmine'])
    run(['python3', str(SHELL_MANAGER), 'jasmine', 'check'])
    print('MimiRelation Pi/TUIOS/Fish/Starship, canonical checkout and profile: verified')


def sync_skills():
    agents = Path.home() / 'c/agents'
    archive = io.BytesIO()
    with tarfile.open(fileobj=archive, mode='w') as tar:
        for skill in json.loads((HERE / 'skills.json').read_text()):
            assert skill['name'] in ['read-the-damn-docs', 'contextual-commit']
            source = (agents / skill['source']).resolve()
            assert source.is_relative_to(agents.resolve())
            assert hashlib.sha256(source.read_bytes()).hexdigest() == skill['sha256'], 'Selected skill source drift'
            entry = tar.gettarinfo(str(source), arcname=skill['name'] + '/SKILL.md')
            entry.mode = 0o600
            with source.open('rb') as content:
                tar.addfile(entry, content)
    remote('install', '-d', '-m', '0700', ROOT + '/profile/skills')
    remote('tar', '-xf', '-', '--no-same-owner', '-C', ROOT + '/profile/skills', payload=archive.getvalue())


def sync_sources():
    names = ['launch.sh', 'context.md', 'starship.toml', 'shell.bash', 'tuios-link.sh', 'pilot.json', 'experiment/context.md']
    for dest, sources in [(ROOT, names), (DECL, FILES)]:
        archive = io.BytesIO()
        with tarfile.open(fileobj=archive, mode='w') as tar:
            for name in sources:
                entry = tar.gettarinfo(str(HERE / name), arcname=name)
                entry.mode = 0o700 if name.endswith(('.sh', '.py')) else 0o600
                with (HERE / name).open('rb') as content:
                    tar.addfile(entry, content)
        remote('tar', '-xf', '-', '--no-same-owner', '-C', dest, payload=archive.getvalue())


def tunnel():
    # Attaching must not require a Mac Git agent, or even a working Gitea endpoint.
    run(['tuios', 'hosts', 'test', 'jasmine'], capture_output=True)
    print('TUIOS: ready. Git uses the Jasmine deploy key. App: https://host.tailnet.example/', flush=True)


def require_local_agent():
    # Explicit supplemental relay only; the default attach uses the host deploy key.
    probe = subprocess.run(['ssh-add', '-l'], capture_output=True, text=True)
    if probe.returncode == 2:
        raise SystemExit('Local SSH agent unreachable (' + probe.stderr.strip() + ').\n'
                         'Open and unlock 1Password (Settings > Developer > SSH agent), '
                         'then check with: ssh-add -l')
    if probe.returncode != 0:
        raise SystemExit('Local SSH agent has no keys: unlock 1Password, then check with: ssh-add -l')


def relay_agent():
    require_local_agent()
    run(['tuios', 'hosts', 'test', 'jasmine'], capture_output=True)
    # A dedicated OpenSSH connection keeps the Git agent alive independently of
    # TUIOS's stdio proxy. The app itself is only served on its Tailscale origin.
    state = Path.home() / '.local/state/infra/mimirelation-dev'
    state.mkdir(parents=True, mode=0o700, exist_ok=True)
    state.chmod(0o700)
    control = str(state / 'ssh-control')
    probe = subprocess.run(['ssh', '-S', control, '-O', 'check', 'mimirelation'],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if probe.returncode == 0:
        # A sleeping Mac can leave a locally alive master with a dead network link.
        try:
            subprocess.run(['ssh', '-S', control, 'mimirelation', 'true'], check=True, timeout=8,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            text('test', '-S', '/run/mimirelation-dev/ssh-agent.sock')
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
            subprocess.run(['ssh', '-S', control, '-O', 'exit', 'mimirelation'])
            probe.returncode = 1
    if probe.returncode != 0:
        run(['ssh', '-f', '-T', '-o', 'ServerAliveInterval=15', '-o', 'ServerAliveCountMax=3',
             '-o', 'ControlMaster=yes', '-o', 'ControlPath=' + control,
             'mimirelation', ROOT + '/tuios-link.sh --keep-forwarding'])
    try:
        text('test', '-S', '/run/mimirelation-dev/ssh-agent.sock')
    except subprocess.CalledProcessError:
        raise SystemExit('Connected, but Jasmine received no forwarded agent '
                         '(/run/mimirelation-dev/ssh-agent.sock is dead).\n'
                         'Check ssh-add -l locally, then rerun: mimirelation') from None
    print('Forwarded Git agent: ready. App: https://host.tailnet.example/', flush=True)


def experiment():
    """Expose the fictional #121 demo through a dedicated, reusable SSH tunnel."""
    health = json.loads(text('curl', '--fail', '--silent', '--show-error',
                             'http://127.0.0.1:8791/api/health'))
    assert health.get('ok') is True and health.get('fictional') is True, 'Demo is not ready on Jasmine'
    state = Path.home() / '.local/state/infra/mimirelation-dev'
    state.mkdir(parents=True, mode=0o700, exist_ok=True)
    control = str(state / 'experiment-ssh-control')
    probe = subprocess.run(['ssh', '-S', control, '-O', 'check', 'mimirelation'],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if probe.returncode == 0:
        try:
            subprocess.run(['ssh', '-S', control, 'mimirelation', 'true'], check=True, timeout=8,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
            subprocess.run(['ssh', '-S', control, '-O', 'exit', 'mimirelation'],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            probe.returncode = 1
    if probe.returncode != 0:
        run(['ssh', '-f', '-N', '-T', '-o', 'ForwardAgent=no',
             '-o', 'ExitOnForwardFailure=yes', '-o', 'ServerAliveInterval=15',
             '-o', 'ServerAliveCountMax=3', '-o', 'ControlMaster=yes',
             '-o', 'ControlPath=' + control, '-L', '127.0.0.1:8791:127.0.0.1:8791', 'mimirelation'])
    print('Expérimentation #121 (contacts fictifs) : http://127.0.0.1:8791', flush=True)


def ensure_session():
    # TUIOS "kill and quit" destroys the session; recreate it instead of failing to attach.
    # Pi starts with --continue, so the latest conversation resumes.
    sessions = json.loads(text('/root/.local/bin/tuios', 'ls', '--json'))
    if any(s.get('name') == C['session'] for s in sessions):
        return False
    remote('/root/.local/bin/tuios', 'new', C['session'], '-d', '--cwd', ROOT + '/mimirelation')
    remote('/root/.local/bin/tuios', 'new-window', 'pi', '--session', C['session'],
           '--cwd', ROOT + '/mimirelation', '--keep-open', '--', ROOT + '/launch.sh', '--continue')
    print('Session ' + C['session'] + ' recreated (shell + Pi --continue).', flush=True)
    return True


def start():
    check()
    if not ensure_session():
        print('Existing session preserved; attach without replaying an agent.')
        return
    print('Attach: mimirelation (or tuios attach --host jasmine mimirelation for terminal only)')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode', nargs='?', default='dry-run', choices=['dry-run', 'apply', 'connect', 'sync-sources', 'sync-skills', 'tunnel', 'relay-agent', 'attach', 'experiment', 'check', 'start', 'smoke'])
    parser.add_argument('--source', type=Path, default=Path.home() / 'c/mimirelation')
    options = parser.parse_args()
    if options.mode == 'dry-run':
        print(json.dumps(C, indent=2))
        print('apply: apt git/rg, checksum-pinned Starship/TUIOS, locked Pi, Git bundle and npm ci in isolated checkout.')
        print('start: detached shell + Pi; project skills discovery enabled. App: https://host.tailnet.example/')
        print('Preserve Mutagen and the existing MimiRelation service. No Git branch/push, data migration or cleanup.')
    elif options.mode == 'apply':
        apply(options.source)
    elif options.mode == 'sync-skills':
        sync_skills()
    elif options.mode == 'sync-sources':
        sync_sources()
    elif options.mode == 'tunnel':
        tunnel()
    elif options.mode == 'relay-agent':
        relay_agent()
    elif options.mode == 'experiment':
        experiment()
    elif options.mode == 'attach':
        tunnel()
        ensure_session()
        run(['tuios', 'attach', '--host', 'jasmine', C['session']])
    elif options.mode == 'connect':
        connect()
    elif options.mode == 'check':
        check()
    elif options.mode == 'start':
        start()
    else:
        check()
        remote(ROOT + '/launch.sh', '--tools', 'read', '--no-session', '--print',
               'Lis package.json. Réponds en français en trois lignes : le projet, son runtime et JASMINE_PI_OK. Ne modifie aucun fichier.')

"""Module distant fixe des outils d'agent (#899), sans lecture de secrets.

Installation et authentification sont distinctes. Aucun redémarrage du gateway.
Le contrôleur fournit uniquement des exécutables préparés et épinglés.
"""
import base64
import fcntl
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.request

CAPS = ('gogcli', 'beeper-cli', 'beeper-server')
STATE = Path('/var/lib/hermes-integrations')
STORE = Path('/opt/infra/agent-tools')
BIN = Path('/usr/local/bin')
UNIT = Path('/etc/systemd/system/beeper-server.service')


class Refused(ValueError):
    pass


def require(ok, code):
    if not ok:
        raise Refused(code)


def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(',', ':')).encode()).hexdigest()


def file_hash(path, algorithm='sha256'):
    value = hashlib.new(algorithm)
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            value.update(chunk)
    return value


def file_digest(path):
    return file_hash(path).hexdigest()


def regular(path):
    return path.is_file() and not path.is_symlink()


def tree(root):
    """Empreinte des fichiers/modes/liens ; jamais des données privées du profil."""
    values = []
    for p in sorted(root.rglob('*')):
        rel = str(p.relative_to(root))
        mode = stat.S_IMODE(p.lstat().st_mode)
        if p.is_symlink():
            value = ['link', os.readlink(p)]
        elif p.is_file():
            value = ['file', file_digest(p)]
        elif p.is_dir():
            value = ['dir']
        else:
            raise Refused('unsupported-release-entry')
        values.append([rel, mode, value])
    return digest(values)


def run(args, **kwargs):
    """Aucune sortie brute d'un outil ou d'un serveur n'est exposée."""
    result = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                            timeout=kwargs.pop('timeout', 60), **kwargs)
    require(result.returncode == 0, 'command-failed')
    return result.stdout


def paths(cap):
    return STORE / cap, BIN / ('gog-pro' if cap == 'gogcli' else 'beeper')


def wrapper(cap):
    binary = STORE / cap / 'bin' / ('gog' if cap == 'gogcli' else 'beeper')
    if cap == 'beeper-cli':
        return ('#!/bin/sh\nset -eu\numask 077\n'
                'export BEEPER_CLI_CONFIG_DIR=/var/lib/hermes-integrations/beeper/.beeper\n'
                'export HOME=/var/lib/hermes-integrations/beeper\n'
                f'exec {binary} "$@"\n')
    return ('#!/usr/bin/env python3\n'
            'import os,stat,sys\nfrom pathlib import Path\n'
            'p=Path("/var/lib/hermes-integrations/google-pro/keyring-password")\n'
            'try:\n s=p.lstat(); assert stat.S_ISREG(s.st_mode) and stat.S_IMODE(s.st_mode)==0o600 and s.st_uid==os.geteuid()\n'
            'except (OSError,AssertionError):\n sys.exit("gog-pro: missing or unsafe credential")\n'
            'env={k:v for k,v in os.environ.items() if not k.startswith("GOG_")}\n'
            'env.update(GOG_HOME="/var/lib/hermes-integrations/google-pro",GOG_ACCOUNT="you@example.com",GOG_CLIENT="default",GOG_KEYRING_BACKEND="file",GOG_KEYRING_SERVICE_NAME="gogcli-pro",GOG_KEYRING_PASSWORD=p.read_text().rstrip("\\n"))\n'
            f'os.execve("{binary}",["gog",*sys.argv[1:]],env)\n')


def unit():
    return ('[Unit]\nDescription=Beeper Server local pour Hermes\nAfter=network-online.target\nWants=network-online.target\n\n'
            '[Service]\nType=simple\nUser=root\nUMask=0077\n'
            'Environment=HOME=/var/lib/hermes-integrations/beeper\n'
            'Environment=BEEPER_SERVER_DATA_DIR=/var/lib/hermes-integrations/beeper/.beeper/profiles/server/server\n'
            'ExecStart=/var/lib/hermes-integrations/beeper/.beeper/bin/beeper-server --host=127.0.0.1 --port=23373 --data-dir=/var/lib/hermes-integrations/beeper/.beeper/profiles/server/server --server-env=production\n'
            'Restart=on-failure\nRestartSec=10\nNoNewPrivileges=true\nPrivateTmp=true\nProtectSystem=strict\nProtectHome=true\n'
            'ReadWritePaths=/var/lib/hermes-integrations/beeper\n\n[Install]\nWantedBy=multi-user.target\n')


def present(cap, pin):
    root, launcher = paths(cap)
    receipt = STORE / (cap + '.json')
    if not root.exists() and not root.is_symlink() and not receipt.exists() and not launcher.exists() and not launcher.is_symlink():
        return 'absent'
    if not regular(receipt) or root.is_symlink() or not root.is_dir():
        return 'conflict'
    try:
        saved = json.loads(receipt.read_text())
        if saved['pin'] != pin:
            return 'version-different'
        if saved['tree'] != tree(root) or saved['wrapper'] != hashlib.sha256(wrapper(cap).encode()).hexdigest():
            return 'conflict'
        if not regular(launcher) or launcher.read_text() != wrapper(cap) or stat.S_IMODE(launcher.stat().st_mode) != 0o755:
            return 'conflict'
    except (KeyError, ValueError, OSError):
        return 'conflict'
    return 'conform'


def gog_alias_present():
    alias = BIN / 'gog'
    if alias.is_symlink():
        return 'conform' if (os.readlink(alias) == str(BIN / 'gog-pro')
                             and alias.lstat().st_uid == os.geteuid()) else 'conflict'
    return 'conflict' if alias.exists() else 'absent'


def server_present(pin):
    receipt = STORE / 'beeper-server.json'
    home = STATE / 'beeper/.beeper'
    installation = home / 'apps'
    if not receipt.exists():
        return 'conflict' if installation.exists() or UNIT.exists() else 'absent'
    try:
        require(regular(receipt), 'receipt')
        saved = json.loads(receipt.read_text())
        if saved['pin'] != pin:
            return 'version-different'
        require(installation.is_dir() and not installation.is_symlink(), 'installation')
        require(saved['tree'] == tree(installation), 'tree')
        require(regular(UNIT) and UNIT.read_text() == unit(), 'unit')
        link = home / 'bin/beeper-server'
        require(link.is_symlink() and link.resolve().is_relative_to(installation.resolve()) and os.access(link, os.X_OK), 'binary')
        target = json.loads((home / 'targets/server.json').read_text())
        require(target['type'] == 'server' and target['baseURL'] == 'http://127.0.0.1:23373' and target['dataDir'] == str(home / 'profiles/server/server'), 'target')
    except (OSError, ValueError, KeyError):
        return 'conflict'
    return 'conform'


def observe(request):
    require(request['capability'] in CAPS, 'unknown-capability')
    cap = request['capability']
    desired = request['pins'][cap]
    require(platform.system() == 'Linux' and platform.machine() == 'x86_64', 'unsupported-platform')
    state = server_present(desired) if cap == 'beeper-server' else present(cap, desired)
    resources = [{'id': cap, 'state': state}]
    operations = [{'action': 'install', 'resource': cap}] if state == 'absent' else []
    alias_conflict = False
    if cap == 'gogcli':
        alias_state = gog_alias_present()
        resources.append({'id': 'gog-alias', 'state': alias_state})
        alias_conflict = alias_state == 'conflict'
        if alias_state == 'absent':
            operations.append({'action': 'link', 'resource': 'gog-alias'})
    if cap == 'beeper-server':
        dependency = present('beeper-cli', request['pins']['beeper-cli'])
        resources.insert(0, {'id': 'beeper-cli', 'state': dependency})
    journal = STORE / (cap + '.journal.json')
    head = json.loads(journal.read_text()) if regular(journal) else None
    require(not journal.is_symlink(), 'journal-symlink')
    blocked = alias_conflict or state in ('conflict', 'unknown', 'version-different') or any(r['id'] not in (cap, 'gog-alias') and r['state'] != 'conform' for r in resources)
    # Une écriture interrompue doit être examinée, jamais rejouée automatiquement.
    blocked = blocked or bool(head and head.get('event') != 'finished')
    value = {'api_version': 'infra.jeremiealcaraz.com/agent-tools-plan/v1', 'host': request['host'], 'capability': cap,
             'source_sha256': request['source_sha256'], 'desired': desired, 'resources': resources,
             'operations': operations,
             'blocked': blocked, 'authentication': 'separate', 'activation': 'separate', 'journal': head}
    value['sha256'] = digest(value)
    return value


def private_directory(path):
    for p in [path, *path.parents]:
        require(not p.is_symlink(), 'directory-symlink')
    path.mkdir(parents=True, mode=0o700, exist_ok=True)
    require(path.is_dir() and path.stat().st_uid == os.geteuid() and stat.S_IMODE(path.stat().st_mode) == 0o700, 'unsafe-private-directory')


def write_new(path, content, mode=0o600):
    path.parent.mkdir(parents=True, exist_ok=True)
    fd = os.open(path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, mode)
    os.fchmod(fd, mode)
    with os.fdopen(fd, 'wb') as stream:
        stream.write(content)
        stream.flush()
        os.fsync(stream.fileno())


def journal(cap, event, fingerprint):
    p = STORE / (cap + '.journal.json')
    fd, temporary = tempfile.mkstemp(dir=STORE)
    try:
        with os.fdopen(fd, 'w') as stream:
            json.dump({'event': event, 'plan': fingerprint}, stream)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, p)
    finally:
        Path(temporary).unlink(missing_ok=True)


def install_binary(request):
    cap = request['capability']
    root, launcher = paths(cap)
    private_directory(STATE)
    private_directory(STATE / ('google-pro' if cap == 'gogcli' else 'beeper'))
    root.mkdir(mode=0o755)
    (root / 'bin').mkdir(mode=0o755)
    payload = request['payload']
    binary = base64.b64decode(payload['base64'], validate=True)
    require(hashlib.sha256(binary).hexdigest() == payload['sha256'] == request['pins'][cap]['binary_sha256'], 'payload-integrity')
    require(binary.startswith(b'\x7fELF'), 'not-linux-executable')
    write_new(root / 'bin' / ('gog' if cap == 'gogcli' else 'beeper'), binary, 0o755)
    write_new(launcher, wrapper(cap).encode(), 0o755)
    if cap == 'beeper-cli':
        output = run([str(root / 'bin/beeper'), '--version'], env={'HOME': str(STATE / 'beeper'), 'PATH': '/usr/bin:/bin'}, timeout=30)
        require(request['pins'][cap]['version'].encode() in output, 'binary-version')
    write_new(STORE / (cap + '.json'), json.dumps({'pin': request['pins'][cap], 'tree': tree(root), 'wrapper': hashlib.sha256(wrapper(cap).encode()).hexdigest()}).encode())


def install_server(request):
    # #901 : `beeper install server` installe toujours la dernière version du feed, sans
    # option de version. On installe donc l'archive épinglée elle-même (URL + SHA512),
    # avec la disposition du CLI (apps/server/<canal>-<version>, bin/, installations.json),
    # puis le CLI officiel déclare la cible. Le feed peut avancer sans casser une reconstruction.
    pin = request['pins']['beeper-server']
    private_directory(STATE)
    private_directory(STATE / 'beeper')
    home = STATE / 'beeper/.beeper'
    for p in (home, home / 'apps', home / 'bin'):
        require(not p.is_symlink(), 'directory-symlink')
    require(not (home / 'apps').exists() and not (home / 'bin/beeper-server').exists()
            and not (home / 'installations.json').exists(), 'server-leftovers')
    staging = Path(tempfile.mkdtemp(prefix='.server-install.', dir=STATE / 'beeper'))
    try:
        archive = staging / 'server.tar.gz'
        # The Beeper CDN answers 403 to Python's default User-Agent.
        fetch = urllib.request.Request(pin['url'], headers={'User-Agent': 'infra-agent-tools/1'})
        with urllib.request.urlopen(fetch, timeout=60) as stream, archive.open('wb') as out:
            shutil.copyfileobj(stream, out, 1024 * 1024)
        actual = base64.b64encode(file_hash(archive, 'sha512').digest()).decode()
        require(actual == pin['sha512'], 'server-archive-integrity')
        member = f"beeper-server-{pin['version']}-linux-x64/beeper-server"
        with tarfile.open(archive) as handle:
            entry = handle.getmember(member)
            require(entry.isfile(), 'server-binary-not-regular')
            version_dir = staging / f"{pin['channel']}-{pin['version']}"
            version_dir.mkdir(mode=0o755)
            binary = version_dir / 'beeper-server'
            with handle.extractfile(entry) as src, binary.open('wb') as out:
                shutil.copyfileobj(src, out, 1024 * 1024)
        require(binary.read_bytes()[:4] == b'\x7fELF', 'not-linux-executable')
        os.chmod(binary, 0o755)
        archive.unlink()
        (home / 'apps/server').mkdir(parents=True, mode=0o755)
        os.chmod(home / 'apps', 0o755)
        final = home / 'apps/server' / version_dir.name
        os.replace(version_dir, final)
    finally:
        shutil.rmtree(staging, ignore_errors=True)
    (home / 'bin').mkdir(mode=0o755, exist_ok=True)
    os.symlink(str(final / 'beeper-server'), home / 'bin/beeper-server')
    now = time.strftime('%Y-%m-%dT%H:%M:%S.000Z', time.gmtime())
    write_new(home / 'installations.json', json.dumps({'server': {
        'kind': 'server', 'channel': pin['channel'], 'serverEnv': pin['environment'],
        'bundleID': 'com.automattic.beeper.server', 'version': pin['version'],
        'path': str(home / 'bin/beeper-server'), 'feedURL': pin['feed_url'], 'downloadURL': pin['url'],
        'installedAt': now, 'updatedAt': now}}).encode())
    cli = str(STORE / 'beeper-cli/bin/beeper')
    # The CLI unpacks itself through TMPDIR; a throw-away dir leaves no archive behind.
    with tempfile.TemporaryDirectory(prefix='.cli-tmp.', dir=STATE / 'beeper') as cli_tmp:
        env = {'HOME': str(STATE / 'beeper'), 'BEEPER_CLI_CONFIG_DIR': str(home), 'PATH': '/usr/bin:/bin', 'TMPDIR': cli_tmp}
        run([cli, 'targets', 'add', 'server', 'server', '--port', '23373', '--server-env', 'production', '--default', '--json'], env=env)
    write_new(UNIT, unit().encode(), 0o644)
    run(['systemctl', 'daemon-reload'])
    write_new(STORE / 'beeper-server.json', json.dumps({'pin': pin, 'tree': tree(home / 'apps')}).encode())


def apply(request):
    require(os.geteuid() == 0 and platform.node() == request.get('target_node', request['host']), 'wrong-target')
    # Le dossier et le verrou sont les seuls effets permis avant la relecture du plan.
    require(not STORE.is_symlink(), 'store-symlink')
    STORE.mkdir(parents=True, exist_ok=True, mode=0o700)
    lock_path = STORE / '.lock'
    require(not lock_path.is_symlink(), 'lock-symlink')
    with lock_path.open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        current = observe(request)
        expected = request['expected']
        require(current == expected, 'stale-plan')
        require(not current['blocked'], 'blocked-plan')
        if not current['operations']:
            return {'state': 'unchanged', 'changed': 0, 'plan_sha256': current['sha256']}
        cap = request['capability']
        journal(cap, 'started', current['sha256'])
        try:
            if any(op['action'] == 'install' for op in current['operations']):
                if cap == 'beeper-server':
                    install_server(request)
                else:
                    install_binary(request)
            if cap == 'gogcli' and any(op['resource'] == 'gog-alias' for op in current['operations']):
                require(present(cap, request['pins'][cap]) == 'conform', 'alias-target-unconfirmed')
                os.symlink(str(BIN / 'gog-pro'), BIN / 'gog')
            require((server_present(request['pins'][cap]) if cap == 'beeper-server' else present(cap, request['pins'][cap])) == 'conform', 'postflight')
            require(cap != 'gogcli' or gog_alias_present() == 'conform', 'alias-postflight')
            journal(cap, 'finished', current['sha256'])
        except Exception as exc:
            # Types/codes statiques seulement, jamais message d’outil ni donnée privée.
            code = str(exc) if isinstance(exc, Refused) else type(exc).__name__
            return {'state': 'partial', 'changed': 0, 'code': code, 'plan_sha256': current['sha256']}
        return {'state': 'changed', 'changed': 1, 'plan_sha256': current['sha256'], 'authentication': 'separate', 'activation': 'separate'}


def main():
    try:
        request = json.load(sys.stdin)
        require(request['host'] == 'hyacinth', 'unsupported-host')
        # Only the #901 recreation rehearsal CT may stand in for hyacinth.
        require(request.get('target_node', 'hyacinth') in ('hyacinth', 'hyacinth-rehearsal'), 'unsupported-target-node')
        result = apply(request) if request['phase'] == 'apply' else observe(request)
        print(json.dumps(result))
        return 2 if result.get('blocked') or result.get('state') == 'partial' else 0
    except Exception as exc:
        print(json.dumps({'state': 'refused', 'code': str(exc) if isinstance(exc, Refused) else 'control-failed'}))
        return 2


if __name__ == '__main__':
    sys.exit(main())

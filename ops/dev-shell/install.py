#!/usr/bin/env python3
"""Remote half of the opt-in Debian interactive shell profile (payload via stdin)."""
import hashlib
import io
import json
import os
from pathlib import Path
import pwd
import shutil
import subprocess
import tarfile
import urllib.request

PACKAGES = ['fish', 'git', 'ripgrep', 'fd-find', 'bat', 'fzf', 'tree', 'htop', 'nano']
START = '# BEGIN infra-dev-shell'
END = '# END infra-dev-shell'


def run(args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def services(names):
    return {name: run(['systemctl', 'show', name, '--property=MainPID,ActiveState'],
                      capture_output=True, text=True).stdout for name in names}


def execute(payload):
    cfg = payload['config']
    assert os.geteuid() == 0 and cfg['user'] == 'root', 'Only the Debian root backend is implemented'
    assert run(['hostname'], capture_output=True, text=True).stdout.strip() == payload['host']
    assert 'ID=debian' in Path('/etc/os-release').read_text().splitlines()
    assert Path(cfg['repo'], '.git').is_dir(), 'Expected real Git checkout'
    assert os.access(cfg['starship'], os.X_OK), 'Install the workload-pinned Starship first'
    assert os.access(cfg['pi'], os.X_OK), 'Pi launcher missing'
    root = Path(cfg['state_root'])
    account = Path(pwd.getpwnam(cfg['user']).pw_dir)
    loader = account / '.config/fish/conf.d/50-infra-dev-shell.fish'
    bashrc = account / '.bashrc'
    receipt_path = root / 'receipt.json'
    receipt = json.loads(receipt_path.read_text()) if receipt_path.exists() else None
    block = (START + '\ncase "$-" in *i*)\n'
             '  if [ -x /usr/bin/fish ] && [ -r "' + str(loader) + '" ]; then\n'
             '    exec /usr/bin/fish\n  fi\n;; esac\n' + END)
    bash = bashrc.read_text() if bashrc.exists() else ''
    if receipt:
        assert receipt['host'] == payload['host'], 'Profile belongs to another host'
        for name, expected in receipt['files'].items():
            assert Path(name).is_file() and digest(Path(name)) == expected, 'Managed file drift: ' + name
        assert block in bash and bash.count(START) == 1 and bash.count(END) == 1, 'Managed Bash block drift'
    else:
        assert not loader.exists() and not loader.is_symlink(), 'Existing Fish loader needs review'
        assert START not in bash and END not in bash, 'Existing Bash profile needs review'
        assert not root.exists(), 'Unreceipted profile directory needs review'
    if payload['mode'] == 'check':
        assert receipt, 'Shell profile is not installed'
        assert receipt['config'] == cfg, 'Host declaration changed; apply it first'
        for name, content in payload['files'].items():
            assert (root / name).read_text() == content, 'Source drift: ' + name
    else:
        before = services(cfg.get('preserve_services', []))
        env = {**os.environ, 'DEBIAN_FRONTEND': 'noninteractive', 'NEEDRESTART_MODE': 'l'}
        missing = [p for p in PACKAGES + cfg.get('extra_packages', []) if subprocess.run(
            ['dpkg-query', '-W', '-f=${Status}', p], capture_output=True, text=True
        ).stdout.strip() != 'install ok installed']
        if missing:
            run(['apt-get', 'update', '-qq'], env=env)
            run(['apt-get', 'install', '-y', '--no-install-recommends', *missing], env=env)
        root.mkdir(mode=0o700, parents=True, exist_ok=True)
        root.chmod(0o700)
        tools = json.loads(payload['files']['tools.json'])
        eza = root / 'bin/eza'
        if not eza.exists() or json.loads((root / 'tools.json').read_text())['eza'] != tools['eza']:
            assert os.uname().machine == 'x86_64', 'Pinned eza archive requires x86_64'
            spec = tools['eza']
            with urllib.request.urlopen(spec['archive_url'], timeout=30) as response:
                archive = response.read(32 * 1024 * 1024)
            assert hashlib.sha256(archive).hexdigest() == spec['archive_sha256'], 'eza archive checksum mismatch'
            with tarfile.open(fileobj=io.BytesIO(archive), mode='r:gz') as tar:
                members = [m for m in tar.getmembers() if m.isfile() and Path(m.name).name == 'eza']
                assert len(members) == 1 and members[0].size < 32 * 1024 * 1024
                binary = tar.extractfile(members[0]).read()
            eza.parent.mkdir(mode=0o700, exist_ok=True)
            eza.write_bytes(binary)
            eza.chmod(0o700)
        assert tools['eza']['version'] in run([str(eza), '--version'], capture_output=True, text=True).stdout
        for name, content in payload['files'].items():
            target = root / name
            target.write_text(content)
            target.chmod(0o600)
        lines = ['# Generated from the host-owned dev-shell.json.']
        for key, value in [('INFRA_DEV_SHELL_ROOT', str(root)), ('INFRA_DEV_REPO', cfg['repo']),
                           ('INFRA_DEV_PI', cfg['pi']), ('INFRA_DEV_STARSHIP', cfg['starship'])]:
            lines.append("set -g " + key + " '" + value + "'")
        lines.append('set -g INFRA_DEV_EXTRA_PATHS ' + ' '.join("'" + p + "'" for p in cfg['extra_paths']))
        if cfg.get('agent_socket'):
            lines.append("set -g INFRA_DEV_AGENT_SOCKET '" + cfg['agent_socket'] + "'")
        for key, value in sorted(cfg.get('environment', {}).items()):
            lines.append('set -gx ' + key + " '" + value + "'")
        env_path = root / 'environment.fish'
        env_path.write_text('\n'.join(lines) + '\n')
        env_path.chmod(0o600)
        loader.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        loader.write_text("# Managed by infra ops/dev-shell\nstatus is-interactive; or return\n"
                          "source '" + str(env_path) + "'\nsource '" + str(root / 'config.fish') + "'\n")
        loader.chmod(0o600)
        if not receipt:
            (root / 'bashrc.before').write_text(bash)
            (root / 'bashrc.before').chmod(0o600)
            bashrc.write_text(bash + '\n' + block + '\n')
        run(['/usr/bin/fish', '--no-config', '--no-execute', str(root / 'config.fish')])
        managed = [root / name for name in payload['files']] + [loader, env_path, eza]
        result = {'host': payload['host'], 'config': cfg,
                  'files': {str(path): digest(path) for path in managed}}
        temp = receipt_path.with_suffix('.tmp')
        temp.write_text(json.dumps(result, indent=2) + '\n')
        temp.chmod(0o600)
        temp.replace(receipt_path)
        assert services(cfg.get('preserve_services', [])) == before, 'Preserved service state/PID changed'
    eza_version = json.loads(payload['files']['tools.json'])['eza']['version']
    assert eza_version in run([str(root / 'bin/eza'), '--version'], capture_output=True, text=True).stdout
    for package in cfg.get('extra_packages', []):
        assert run(['dpkg-query', '-W', '-f=${Status}', package], capture_output=True,
                   text=True).stdout.strip() == 'install ok installed', 'Missing package: ' + package
    for command in ['fish', 'git', 'rg', 'fdfind', 'batcat', 'fzf', 'tree', 'htop', 'nano']:
        assert shutil.which(command), 'Missing tool: ' + command
    run(['/usr/bin/fish', '-i', '-c',
         'test "$STARSHIP_CONFIG" = "$INFRA_DEV_SHELL_ROOT/starship.toml"; or exit 1; '
         'functions -q c pi bat fd ll la lla fish_prompt; or exit 1; '
         'abbr --query gs; or exit 1; '
         'bind \\cr | string match -q "*fzf-history-widget*"; or exit 1; '
         'c; or exit 1; test "$PWD" = "$INFRA_DEV_REPO"; or exit 1; '
         'printf "FISH_PROFILE_OK\\n"'], env={**os.environ, 'TERM': 'xterm-256color'})
    print('Interactive Fish/Starship profile verified on ' + payload['host'], flush=True)


if __name__ == '__main__':
    execute(PAYLOAD)  # supplied by manage.py; no credentials in this payload

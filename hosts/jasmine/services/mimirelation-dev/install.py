#!/usr/bin/env python3
"""Apply the declared Jasmine-only tooling. Never restarts MimiRelation."""
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import urllib.request

HERE = Path(__file__).resolve().parent
C = json.loads((HERE / 'pilot.json').read_text())
ROOT = Path('/srv/jasmine-pi-dev')
RUNTIME = Path('/opt/infra/jasmine-pi-dev')
assert C['root'] == str(ROOT) and C['ctid'] == 157


def run(args, **kw):
    return subprocess.run(args, check=True, **kw)


def output(args):
    return run(args, capture_output=True, text=True).stdout.strip()


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def apply():
    raise SystemExit('Historical infra#854 installer retired: use the infra#858 harmonization manager for the active workspace.')
    assert os.geteuid() == 0
    assert output(['hostname']) == 'jasmine'
    assert output(['node', '--version']) == C['node_version']
    assert Path(C['credential_file']).is_file(), 'Existing Clover credential missing'
    before = output(['systemctl', 'show', 'mimirelation', '--property=MainPID,ActiveState'])
    assert 'ActiveState=active' in before
    if not shutil.which('git') or not shutil.which('rg') or not shutil.which('fdfind'):
        env = dict(os.environ, DEBIAN_FRONTEND='noninteractive', NEEDRESTART_MODE='l')
        run(['apt-get', 'update', '-qq'], env=env)
        run(['apt-get', 'install', '-y', '--no-install-recommends', 'git', 'ripgrep', 'fd-find'], env=env)
    for p in [ROOT, ROOT / 'profile', ROOT / 'sessions', Path('/root/.local/bin')]:
        p.mkdir(parents=True, exist_ok=True)
    fd = Path('/root/.local/bin/fd')
    if not fd.exists():
        fd.symlink_to('/usr/bin/fdfind')
    assert fd.resolve() == Path('/usr/bin/fdfind').resolve()
    ROOT.chmod(0o700)
    (ROOT / 'profile').chmod(0o700)
    (ROOT / 'sessions').chmod(0o700)
    starship = Path('/root/.local/bin/starship')
    if not starship.exists():
        url = 'https://github.com/starship/starship/releases/download/v' + C['starship_version'] + '/starship-x86_64-unknown-linux-musl.tar.gz'
        with urllib.request.urlopen(url, timeout=60) as response:
            archive = response.read(32_000_000)
        assert hashlib.sha256(archive).hexdigest() == C['starship_archive_sha256'], 'Starship checksum mismatch'
        with tarfile.open(fileobj=io.BytesIO(archive), mode='r:gz') as tar:
            member = tar.getmember('starship')
            assert member.isfile()
            with starship.open('xb') as dest:
                dest.write(tar.extractfile(member).read())
        starship.chmod(0o755)
    assert output([str(starship), '--version']).splitlines()[0] == 'starship ' + C['starship_version']
    marker = RUNTIME / 'installed-lock.sha256'
    lock_hash = digest(HERE / 'package-lock.json')
    if not marker.exists():
        assert not (RUNTIME / 'node_modules').exists(), 'Unowned partial Pi install; inspect before retry'
        for name in ['package.json', 'package-lock.json']:
            shutil.copy2(HERE / name, RUNTIME / name)
        env = dict(os.environ, PATH='/opt/infra/mimirelation/node/bin:/usr/local/bin:/usr/bin:/bin')
        run(['npm', 'ci', '--ignore-scripts', '--no-audit', '--no-fund', '--prefix', str(RUNTIME)], env=env)
        marker.write_text(lock_hash + '\n')
    assert marker.read_text().strip() == lock_hash, 'Pi lock drift'
    assert output([str(RUNTIME / 'node_modules/.bin/pi'), '--version']) == C['pi_version']
    for name in ['launch.sh', 'context.md', 'starship.toml', 'shell.bash', 'tuios-link.sh', 'preview.py', 'pilot.json']:
        shutil.copy2(HERE / name, ROOT / name)
        (ROOT / name).chmod(0o700 if name.endswith(('.sh', '.py')) else 0o600)
    for name in ['settings.json', 'models.json']:
        target = ROOT / 'profile' / name
        if target.exists():
            actual = json.loads(target.read_text())
            expected = json.loads((HERE / name).read_text())
            actual.pop('lastChangelogVersion', None)
            assert actual == expected, 'Profile drift: ' + name
        else:
            shutil.copy2(HERE / name, target)
            target.chmod(0o600)
    bashrc = Path('/root/.bashrc')
    content = bashrc.read_text() if bashrc.exists() else ''
    block = '# BEGIN infra jasmine-pi-dev\nif [ -f /srv/jasmine-pi-dev/shell.bash ]; then\n  . /srv/jasmine-pi-dev/shell.bash\nfi\n# END infra jasmine-pi-dev\n'
    if '# BEGIN infra jasmine-pi-dev' in content:
        assert content.count(block) == 1, 'Managed shell block drift'
    else:
        if bashrc.exists() and not (ROOT / 'bashrc.before').exists():
            shutil.copy2(bashrc, ROOT / 'bashrc.before')
        bashrc.write_text(content + '\n' + block)
    assert before == output(['systemctl', 'show', 'mimirelation', '--property=MainPID,ActiveState']), 'Production service changed during tooling install'
    print(json.dumps({'ok': True, 'pi': C['pi_version'], 'starship': C['starship_version'], 'productionServiceUnchanged': True}))


if __name__ == '__main__':
    apply()

"""Remote half of the fixed MimiRelation development checks; payload from manage.py."""
import hashlib
import json
from pathlib import Path
import subprocess


def verify(payload):
    root = Path('/srv/mimirelation-dev')
    config = payload['config']
    def output(*args):
        return subprocess.run(list(args), check=True, capture_output=True, text=True).stdout.strip()
    assert output('hostname') == 'jasmine' and config['root'] == str(root)
    assert output('/opt/infra/mimirelation-dev/node_modules/.bin/pi', '--version') == config['pi_version']
    assert hashlib.sha256(Path('/root/.local/bin/tuios').read_bytes()).hexdigest() == payload['pinned_tuios_sha256']
    assert output('/root/.local/bin/starship', '--version').splitlines()[0] == 'starship ' + config['starship_version']
    assert output('git', '-C', str(root / 'mimirelation'), 'remote', 'get-url', 'origin') == config['source_remote']
    output('git', '-C', str(root / 'mimirelation'), 'cat-file', '-e', config['seed_commit'] + '^{commit}')
    for name, expected in payload['hashes'].items():
        assert hashlib.sha256((root / name).read_bytes()).hexdigest() == expected, 'Source drift: ' + name
    for name, expected in payload['profiles'].items():
        actual = json.loads((root / 'profile' / name).read_text())
        actual.pop('lastChangelogVersion', None)
        assert actual == expected, 'Profile drift: ' + name
    for skill in payload['skills']:
        path = root / 'profile/skills' / skill['name'] / 'SKILL.md'
        assert hashlib.sha256(path.read_bytes()).hexdigest() == skill['sha256']
    print('MIMIRELATION_DEV_SOURCES_OK')

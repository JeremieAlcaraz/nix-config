#!/usr/bin/env python3
"""Fixed Jasmine #879 credential files. Secrets are accepted/emitted only on pipes."""
import argparse
import json
import os
from pathlib import Path
import shlex
import stat
import subprocess
import sys

STATE = Path('/var/lib/mimirelation-gitea')
CHECKOUT = Path('/srv/mimirelation-dev/mimirelation')
ORIGIN = 'https://host.tailnet.example'
ACCOUNT = 'gitea-workspace'
KEY = 'mimirelation-ed25519'
SCOPES = ['read:repository', 'read:user', 'write:issue']


def private(path, directory=False):
    info = path.lstat()
    expected = 0o700 if directory else 0o600
    assert not stat.S_ISLNK(info.st_mode), 'SYMLINK_REFUSED'
    assert (stat.S_ISDIR(info.st_mode) if directory else stat.S_ISREG(info.st_mode)), 'WRONG_FILE_TYPE'
    assert info.st_uid == os.geteuid() and stat.S_IMODE(info.st_mode) == expected, 'UNSAFE_PERMISSIONS'


def put(path, value):
    # Never replace an existing credential silently.
    with path.open('x', encoding='utf-8') as output:
        output.write(value)
    path.chmod(0o600)


def prepare():
    STATE.mkdir(mode=0o700, exist_ok=True)
    private(STATE, True)
    key = STATE / KEY
    assert not key.exists() and not key.is_symlink(), 'KEY_ALREADY_EXISTS'
    subprocess.run(['ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-C', 'jasmine-mimirelation-879', '-f', str(key)], check=True, capture_output=True)
    private(key)
    return {'public_key': (STATE / (KEY + '.pub')).read_text().strip()}


def ssh_command():
    return shlex.join(['ssh', '-F', '/dev/null', '-i', str(STATE / KEY), '-o', 'IdentityAgent=none',
                       '-o', 'IdentitiesOnly=yes', '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=yes',
                       '-o', 'UserKnownHostsFile=/root/.ssh/known_hosts'])


def install(payload):
    private(STATE, True)
    private(STATE / KEY)
    token = payload['api_token']
    assert isinstance(token, str) and len(token) == 40 and all(c in '0123456789abcdef' for c in token), 'INVALID_TOKEN'
    assert payload['account'] == ACCOUNT and sorted(payload['scopes']) == SCOPES, 'WRONG_IDENTITY_OR_SCOPES'
    config = {'logins': [{'name': 'Pi-Issues', 'url': ORIGIN, 'user': ACCOUNT, 'token': token}]}
    install_git()
    put(STATE / 'tea.json', json.dumps(config) + '\n')
    return {'installed': True, 'account': ACCOUNT, 'config': str(STATE / 'tea.json')}


def install_git():
    private(STATE, True)
    private(STATE / KEY)
    old = subprocess.run(['git', '-C', str(CHECKOUT), 'config', '--local', '--get', 'core.sshCommand'], capture_output=True, text=True)
    assert old.returncode == 1 or (old.returncode == 0 and old.stdout.strip() == ssh_command()), 'EXISTING_SSH_COMMAND_REFUSED'
    subprocess.run(['git', '-C', str(CHECKOUT), 'config', '--local', 'core.sshCommand', ssh_command()], check=True)
    return {'git_configured': True}


def export_bundle():
    private(STATE, True)
    private(STATE / KEY)
    # Controller must encrypt the returned bundle in memory, never print it.
    return {'private_key': (STATE / KEY).read_text(), 'public_key': (STATE / (KEY + '.pub')).read_text()}


def restore(bundle):
    assert not STATE.exists() and not STATE.is_symlink(), 'RESTORE_TARGET_EXISTS'
    STATE.mkdir(mode=0o700)
    put(STATE / KEY, bundle['private_key'])
    put(STATE / (KEY + '.pub'), bundle['public_key'])
    derived = subprocess.run(['ssh-keygen', '-y', '-f', str(STATE / KEY)], check=True, capture_output=True, text=True).stdout.strip()
    assert derived.split()[:2] == bundle['public_key'].split()[:2], 'KEY_MISMATCH'
    return install(bundle)


def check():
    private(STATE, True)
    private(STATE / KEY)
    api_configured = (STATE / 'tea.json').exists()
    if api_configured:
        private(STATE / 'tea.json')
        c = json.loads((STATE / 'tea.json').read_text())['logins']
        assert len(c) == 1 and c[0]['name'] == 'Pi-Issues' and c[0]['url'] == ORIGIN and c[0]['user'] == ACCOUNT, 'CONFIG_DRIFT'
    actual = subprocess.run(['git', '-C', str(CHECKOUT), 'config', '--local', '--get', 'core.sshCommand'], capture_output=True, check=True, text=True).stdout.strip()
    assert actual == ssh_command(), 'GIT_CONFIG_DRIFT'
    env = dict(os.environ, SSH_AUTH_SOCK='/nonexistent/879-agent', GIT_TERMINAL_PROMPT='0')
    result = subprocess.run(['git', '-C', str(CHECKOUT), 'ls-remote', 'origin', 'HEAD'], env=env, capture_output=True, timeout=30)
    assert result.returncode == 0, 'GIT_ACCESS_FAILED'
    return {'git_read_without_agent': True, 'private_files': True, 'api_configured': api_configured, 'account': ACCOUNT}


def verify_bundle(bundle):
    private(STATE, True)
    private(STATE / KEY)
    private(STATE / 'tea.json')
    c = json.loads((STATE / 'tea.json').read_text())['logins']
    assert len(c) == 1 and c[0]['url'] == ORIGIN and c[0]['user'] == ACCOUNT, 'CONFIG_DRIFT'
    assert bundle['account'] == ACCOUNT and sorted(bundle['scopes']) == SCOPES, 'WRONG_IDENTITY_OR_SCOPES'
    assert c[0]['token'] == bundle['api_token'], 'CONFIG_DRIFT'
    if 'private_key' in bundle:
        assert (STATE / KEY).read_text() == bundle['private_key'], 'KEY_MISMATCH'
    if 'public_key' in bundle:
        assert (STATE / (KEY + '.pub')).read_text() == bundle['public_key'], 'KEY_MISMATCH'
    return {'credential_matches_source': True}


def check_api():
    private(STATE, True)
    private(STATE / 'tea.json')
    c = json.loads((STATE / 'tea.json').read_text())['logins']
    assert len(c) == 1 and c[0]['url'] == ORIGIN and c[0]['user'] == ACCOUNT, 'CONFIG_DRIFT'
    def request(method, path, expected):
        config = '\n'.join(['url = ' + json.dumps(ORIGIN + '/api/v1' + path),
                            'request = ' + json.dumps(method),
                            'header = ' + json.dumps('Authorization: token ' + c[0]['token'])]) + '\n'
        r = subprocess.run(['/usr/bin/curl', '--disable', '--silent', '--config', '-', '--max-redirs', '0',
                            '--connect-timeout', '10', '--max-time', '25', '--write-out', '\\n%{http_code}'],
                           input=config, capture_output=True, text=True, timeout=30)
        assert r.returncode == 0, 'API_TRANSPORT_FAILED'
        body, status = r.stdout.rsplit('\n', 1)
        assert int(status) in expected, 'API_PERMISSION_CHECK_FAILED'
        return json.loads(body) if int(status) == 200 else None
    identity = request('GET', '/user', [200])
    assert identity['login'] == ACCOUNT and not identity['is_admin'], 'API_IDENTITY_MISMATCH'
    repository = request('GET', '/repos/jeremiealcaraz/mimirelation', [200])
    assert not repository['permissions']['admin'] and repository['permissions']['push'], 'COLLABORATOR_PERMISSION_DRIFT'
    request('GET', '/repos/jeremiealcaraz/mimirelation/issues?limit=1', [200])
    request('GET', '/admin/users?limit=1', [403])
    # All hosts intentionally share this account's repositories; no per-host isolation claim.
    return {'api_from_jasmine': True, 'identity': ACCOUNT, 'non_admin': True,
            'issues_read': True, 'repository_write_scope_denied': None}


def main():
    os.umask(0o077)
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('action', choices=['prepare', 'install', 'install-git', 'export', 'restore', 'check', 'check-api', 'check-api-read', 'verify'])
    a = p.parse_args().action
    try:
        result = {'prepare': prepare, 'export': export_bundle, 'check': check, 'install-git': install_git, 'check-api': check_api, 'check-api-read': check_api}.get(a)
        value = result() if result else {'install': install, 'restore': restore, 'verify': verify_bundle}[a](json.load(sys.stdin))
        print(json.dumps(value))
    except Exception as exc:
        # Only fixed diagnostic codes, never raw subprocess/config/server exceptions.
        reasons = {'SYMLINK_REFUSED', 'WRONG_FILE_TYPE', 'UNSAFE_PERMISSIONS', 'KEY_ALREADY_EXISTS',
                   'INVALID_TOKEN', 'WRONG_IDENTITY_OR_SCOPES', 'EXISTING_SSH_COMMAND_REFUSED',
                   'RESTORE_TARGET_EXISTS', 'KEY_MISMATCH', 'CONFIG_DRIFT', 'GIT_CONFIG_DRIFT',
                   'GIT_ACCESS_FAILED', 'API_TRANSPORT_FAILED', 'API_PERMISSION_CHECK_FAILED',
                   'API_IDENTITY_MISMATCH', 'COLLABORATOR_PERMISSION_DRIFT'}
        reason = str(exc) if isinstance(exc, AssertionError) and str(exc) in reasons else {
            FileNotFoundError: 'REQUIRED_FILE_MISSING', PermissionError: 'FILE_PERMISSION_DENIED',
            subprocess.TimeoutExpired: 'CHECK_TIMEOUT', subprocess.CalledProcessError: 'COMMAND_FAILED',
            FileExistsError: 'EXISTING_FILE_REFUSED'}.get(type(exc), 'CHECK_FAILED')
        print(json.dumps({'error': 'GITEA_ACCESS_FAILED', 'step': a, 'reason': reason}), file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())

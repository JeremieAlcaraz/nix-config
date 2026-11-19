#!/usr/bin/env python3
"""Import initial Google pro depuis stdin ; sorties techniques bornées seulement."""
import hashlib
import json
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile

PROFILE = Path('/var/lib/hermes-integrations/google-pro')
WRAPPER = '/usr/local/bin/gog-pro'
# hyacinth-rehearsal: recreation rehearsal CT (infra#901), same shared pro identity.
TARGET_NODES = ('hyacinth', 'hyacinth-rehearsal')


def require(ok, code):
    if not ok:
        raise ValueError(code)


def private_file(path):
    require(path.is_file() and not path.is_symlink() and path.stat().st_uid == os.geteuid()
            and stat.S_IMODE(path.stat().st_mode) == 0o600, 'unsafe-file')


def call(args):
    require(subprocess.run([WRAPPER, *args], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                          timeout=60).returncode == 0, 'import-failed-inspect-before-retry')


def create(path, content):
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, 'w') as stream:
        stream.write(content)


def main():
    try:
        require(os.geteuid() == 0 and os.uname().nodename in TARGET_NODES, 'wrong-target')
        require(PROFILE.is_dir() and not PROFILE.is_symlink() and stat.S_IMODE(PROFILE.stat().st_mode) == 0o700, 'unsafe-profile')
        payload = json.load(sys.stdin)
        recovery, client, password = payload['recovery'], payload['client'], payload['password']
        token = recovery.get('token', {})
        require(token.get('email') == 'you@example.com' and token.get('client') == 'default'
                and isinstance(token.get('refresh_token'), str) and bool(token['refresh_token'])
                and isinstance(recovery.get('oauth_client'), dict), 'invalid-recovery')
        require(isinstance(password, str) and len(password.strip()) >= 16 and '\n' not in password.rstrip('\n'), 'invalid-password')
        require(isinstance(client, dict) and any(isinstance(v, dict) and v.get('client_id') and v.get('client_secret') for v in client.values()), 'invalid-client')
        require(any(isinstance(v, dict) and v.get('client_id') == recovery['oauth_client'].get('client_id')
                    and (not recovery['oauth_client'].get('client_secret')
                         or v.get('client_secret') == recovery['oauth_client']['client_secret']) for v in client.values()), 'client-recovery-mismatch')
        fingerprint = hashlib.sha256(json.dumps(payload, sort_keys=True).encode()).hexdigest()
        receipt = PROFILE / 'import-receipt.json'
        if receipt.exists():
            private_file(receipt)
            require(json.loads(receipt.read_text()).get('sha256') == fingerprint, 'different-credentials-refused')
            print('{"state":"unchanged"}')
            return 0
        # Aucun état existant sans reçu n’est remplacé ou adopté.
        require(not any(PROFILE.iterdir()), 'existing-profile-inspect-before-import')
        create(PROFILE / 'keyring-password', password.rstrip('\n'))
        (PROFILE / 'data').mkdir(mode=0o700)
        create(PROFILE / 'data/credentials.json', json.dumps(recovery['oauth_client']))
        temporary = []
        try:
            for value, args in [(token, ['auth', 'tokens', 'import']), (client, ['auth', 'credentials', 'set'])]:
                fd, name = tempfile.mkstemp(prefix='.import-', dir=PROFILE)
                temporary.append(name)
                os.fchmod(fd, 0o600)
                with os.fdopen(fd, 'w') as stream:
                    json.dump(value, stream)
                call([*args, name])
            create(receipt, json.dumps({'sha256': fingerprint, 'account': 'you@example.com', 'client': 'default'}))
        finally:
            for name in temporary:
                Path(name).unlink(missing_ok=True)
        print('{"state":"imported","authentication":"requires-readonly-check"}')
        return 0
    except Exception:
        print('{"state":"refused","code":"credential-import-unconfirmed-inspect-before-retry"}')
        return 2


if __name__ == '__main__':
    sys.exit(main())

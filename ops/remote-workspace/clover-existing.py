"""Existing Pi profiles: preserve native installer configuration and key bindings.

Loaded inside the pinned target runner. No default/model rewrite or service restart.
"""
import grp
import pwd
import subprocess


def existing(message, credential):
    ident, profile = message['id'], message['profile']
    host, user, root, provider, model, clover_model, key_path, group, mode, command, can_install = profile['contract']
    require(os.geteuid() == 0 and socket.gethostname().split('.')[0] == host
            and profile['host'] == host and root.startswith(('/srv/', '/var/lib/'))
            and key_path.startswith('/etc/'), 'target-or-profile-mismatch')
    require(message['action'] in ('observe', 'apply'), 'action-invalid')
    uid, gid, bits = pwd.getpwnam(user).pw_uid, grp.getgrnam(group).gr_gid, int(mode, 8)
    key = Path(key_path)
    with private_dir(root, profile_owner=uid, private=ident != 'aster-worker') as fd, private_dir(str(key.parent), private=False) as cf:
        if message['action'] == 'apply':
            fcntl.flock(cf, fcntl.LOCK_EX | fcntl.LOCK_NB)
        allowed = (0o600, 0o644) if ident == 'aster-worker' else (0o600,)
        models = decode(read_file(fd, 'models.json', owner=uid, modes=allowed))['providers']
        settings = decode(read_file(fd, 'settings.json', owner=uid, modes=allowed))
        clover = models['clover']
        require(settings.get('defaultProvider') == provider and settings.get('defaultModel') == model
                and model in [m['id'] for m in models[provider]['models']], 'existing-pi-selection-drift')
        available = [m['id'] for m in clover['models']]
        require(len(available) == len(set(available)) and clover_model in available
                and all(re.fullmatch(r'[a-zA-Z0-9_.:/-]{1,120}', m) for m in available)
                and clover.get('baseUrl') == ENDPOINT and clover.get('api') == 'openai-responses'
                and clover.get('apiKey') == command, 'existing-pi-provider-drift')
        if command.startswith('!cat /run/credentials/'):
            unit, label = command.removeprefix('!cat /run/credentials/').split('/')
            systemd = subprocess.run(['/usr/bin/systemctl', 'cat', unit], capture_output=True, check=True, timeout=5)
            lines = [line.strip() for line in systemd.stdout.splitlines()]
            prefix = ('LoadCredential=' + label + ':').encode()
            require([line for line in lines if line.startswith(prefix)] == [prefix + os.fsencode(key_path)]
                    and b'LoadCredential=' not in lines and b'LoadCredentialEncrypted=' not in lines
                    and not any(line.startswith(('LoadCredentialEncrypted=' + label + ':').encode()) for line in lines),
                    'systemd-credential-binding-drift')
        present = read_file(cf, key.name, required=False, limit=512, group=gid, modes=(bits,))
        require(present is None or KEY.fullmatch(present), 'existing-clover-slot-invalid')
        observed = {'provider': 'conform', 'selection': 'conform', 'default_provider': provider,
                    'clover_models': available, 'credential': 'absent' if present is None else 'present-unverified',
                    'rebuild': 'install-if-absent' if can_install else 'shared-key-verify-only'}
        if message['action'] == 'observe':
            return observed
        require(observed == message['observed'], 'observed-state-changed')
        require(KEY.fullmatch(credential), 'clover-credential-invalid')
        if present is not None:
            require(hmac.compare_digest(present, credential), 'clover-value-differs-no-rotation')
            changed = False
        else:
            require(can_install, 'shared-clover-key-install-refused')
            changed = publish(cf, key.name, None, credential, mode=bits, group=gid)
        return {'changed': changed, 'credential': 'verified-equal-to-source', 'restart_performed': False}

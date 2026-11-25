"""Existing Pi profiles: preserve native installer configuration and key bindings.

Loaded inside the pinned target runner. No default/model rewrite or service restart.
"""
import grp
import pwd
import subprocess

JASMINE_OLD_KEY = '/etc/mimirelation/chat-99/clover-api-key'
JASMINE_DEV_KEY = '/etc/mimirelation-dev/clover.key'
HEAD = '!/usr/bin/head -c 8192 '


def inspect_pi(stack, ident, contract):
    _, user, root, provider, model, clover_model, key_path, _, _, command, _ = contract
    uid = pwd.getpwnam(user).pw_uid
    fd = stack.enter_context(private_dir(root, profile_owner=uid, private=ident != 'aster-worker'))
    allowed = (0o600, 0o644) if ident == 'aster-worker' else (0o600,)
    raw = read_file(fd, 'models.json', owner=uid, modes=allowed)
    doc = decode(raw)
    models = doc['providers']
    settings = decode(read_file(fd, 'settings.json', owner=uid, modes=allowed))
    clover = models['clover']
    require(settings.get('defaultProvider') == provider and settings.get('defaultModel') == model
            and model in [m['id'] for m in models[provider]['models']], 'existing-pi-selection-drift')
    available = [m['id'] for m in clover['models']]
    binding = clover.get('apiKey')
    migration = ident == 'jasmine-dev' and binding == HEAD + JASMINE_OLD_KEY
    require(len(available) == len(set(available)) and clover_model in available
            and all(re.fullmatch(r'[a-zA-Z0-9_.:/-]{1,120}', m) for m in available)
            and clover.get('baseUrl') == ENDPOINT and clover.get('api') == 'openai-responses'
            and (binding == command or migration), 'existing-pi-provider-drift')
    if command.startswith('!cat /run/credentials/'):
        unit, label = command.removeprefix('!cat /run/credentials/').split('/')
        systemd = subprocess.run(['/usr/bin/systemctl', 'cat', unit], capture_output=True, check=True, timeout=5)
        lines = [line.strip() for line in systemd.stdout.splitlines()]
        prefix = ('LoadCredential=' + label + ':').encode()
        require([line for line in lines if line.startswith(prefix)] == [prefix + os.fsencode(key_path)]
                and b'LoadCredential=' not in lines and b'LoadCredentialEncrypted=' not in lines
                and not any(line.startswith(('LoadCredentialEncrypted=' + label + ':').encode()) for line in lines),
                'systemd-credential-binding-drift')
    if migration:
        # The prior and desired binding are both explicit. No other model fields change.
        clover['apiKey'] = command
        pending = (fd, raw, render_json(doc))
    else:
        pending = None
    return {'provider': 'conform', 'selection': 'conform', 'default_provider': provider,
            'clover_models': available, 'binding': 'legacy-dev-pointer' if migration else 'declared'}, pending


def existing(message, credential):
    ident, profile = message['id'], message['profile']
    contract = profile['contract']
    host, _, root, _, _, _, key_path, group, mode, command, can_install = contract
    require(os.geteuid() == 0 and socket.gethostname().split('.')[0] == host
            and profile['host'] == host and root.startswith(('/srv/', '/var/lib/'))
            and key_path.startswith('/etc/'), 'target-or-profile-mismatch')
    action = message['action']
    require(action in ('observe', 'apply'), 'action-invalid')
    gid, bits = grp.getgrnam(group).gr_gid, int(mode, 8)
    key = Path(key_path)
    jasmine = ident == 'jasmine-dev'
    if jasmine:
        require(key_path == JASMINE_DEV_KEY and command == HEAD + JASMINE_DEV_KEY
                and bits == 0o600 and gid == 0 and can_install, 'jasmine-dev-binding-invalid')
    with ExitStack() as stack:
        parent = stack.enter_context(private_dir('/etc', private=False)) if jasmine else None
        if action == 'apply' and jasmine:
            fcntl.flock(parent, fcntl.LOCK_EX | fcntl.LOCK_NB)
        try:
            cf = stack.enter_context(private_dir(str(key.parent), private=jasmine))
        except FileNotFoundError:
            require(jasmine, 'credential-directory-missing')
            cf = None
        if action == 'apply' and not jasmine:
            fcntl.flock(cf, fcntl.LOCK_EX | fcntl.LOCK_NB)
        observed, pending = inspect_pi(stack, ident, contract)
        if jasmine:
            # Keep the active launcher metadata consistent, without touching the
            # retired harmonization bundle or the production chat key.
            workspace = stack.enter_context(private_dir(str(Path(root).parent), private=False))
            old_meta = read_file(workspace, 'pilot.json')
            meta = decode(old_meta)
            require(meta.get('root') == str(Path(root).parent) and meta.get('credential_file') in
                    (JASMINE_OLD_KEY, JASMINE_DEV_KEY), 'jasmine-launcher-binding-drift')
            observed['launcher_binding'] = 'declared' if meta['credential_file'] == JASMINE_DEV_KEY else 'legacy-dev-pointer'
        peers = profile.get('peers', {})
        if ident == 'anemone-telegram':
            require(set(peers) == {'anemone-web'} and peers['anemone-web'][0] == host
                    and peers['anemone-web'][6:9] == contract[6:9] and not peers['anemone-web'][10],
                    'shared-credential-owner-contract-invalid')
            web, _ = inspect_pi(stack, 'anemone-web', peers['anemone-web'])
            observed['shared_consumer'] = {'id': 'anemone-web', **web}
        present = read_file(cf, key.name, required=False, limit=512, group=gid, modes=(bits,)) if cf is not None else None
        require(present is None or KEY.fullmatch(present), 'existing-clover-slot-invalid')
        observed.update(credential='absent' if present is None else 'present-unverified',
                        rebuild='install-if-absent' if can_install else 'verify-via-anemone-telegram-owner')
        if action == 'observe':
            return observed
        require(observed == message['observed'], 'observed-state-changed')
        require(KEY.fullmatch(credential), 'clover-credential-invalid')
        if present is not None:
            require(hmac.compare_digest(present, credential), 'clover-value-differs-no-rotation')
            changed = False
        else:
            require(can_install, 'shared-clover-key-install-refused')
            if cf is None:
                os.mkdir(key.parent.name, 0o700, dir_fd=parent)
                os.fsync(parent)
                cf = stack.enter_context(private_dir(str(key.parent)))
            changed = publish(cf, key.name, None, credential, mode=bits, group=gid)
        if pending:
            changed |= publish(pending[0], 'models.json', pending[1], pending[2])
        if jasmine and meta['credential_file'] != JASMINE_DEV_KEY:
            meta['credential_file'] = JASMINE_DEV_KEY
            changed |= publish(workspace, 'pilot.json', old_meta, render_json(meta))
        if ident == 'anemone-telegram':
            post, _ = inspect_pi(stack, 'anemone-web', peers['anemone-web'])
            require(post == web, 'shared-consumer-changed-during-apply')
        return {'changed': changed, 'credential': 'verified-equal-to-source', 'restart_performed': False}

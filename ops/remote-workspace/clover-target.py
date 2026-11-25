"""Target half of the bounded Clover profile controller. Never prints key material."""
from __future__ import annotations

import base64
import fcntl
import hmac
import json
import os
import re
import socket
import stat
import sys
from contextlib import ExitStack, contextmanager
from pathlib import Path

ENDPOINT = 'https://host.tailnet.example/v1'
PILOTS = {
    'primrose-pi': ('primrose', 'pi', '/srv/cal-worker-dev/profile', '/etc/infra/workspaces/cal-worker'),
    'hyacinth-hermes': ('hyacinth', 'hermes', '/root/.hermes', None),
}
KEY = re.compile(rb'[A-Za-z0-9._~-]{16,512}')
ENV_LINE = re.compile(rb'[ \t]*(?:export[ \t]+)?CLOVER_API_KEY[ \t]*=(.*)')


def require(ok, code):
    if not ok:
        raise ValueError(code)


@contextmanager
def private_dir(path, *, profile_owner=0, private=True):
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    fd = os.open('/', flags)
    try:
        for part in Path(path).parts[1:]:
            nxt = os.open(part, flags, dir_fd=fd)
            os.close(fd)
            fd = nxt
            s = os.fstat(fd)
            require(s.st_uid in (0, profile_owner) and not s.st_mode & 0o022, 'directory-owner-or-mode')
        s = os.fstat(fd)
        require(s.st_uid == profile_owner and (not private or stat.S_IMODE(s.st_mode) == 0o700),
                'profile-directory-not-private')
        yield fd
    finally:
        os.close(fd)


def read_file(fd, name, required=True, limit=524288, *, owner=0, group=None, modes=(0o600,)):
    try:
        child = os.open(name, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW, dir_fd=fd)
    except FileNotFoundError:
        require(not required, 'required-file-missing')
        return None
    with os.fdopen(child, 'rb') as f:
        s = os.fstat(f.fileno())
        require(stat.S_ISREG(s.st_mode) and s.st_uid == owner and (group is None or s.st_gid == group)
                and stat.S_IMODE(s.st_mode) in modes and s.st_nlink == 1 and s.st_size <= limit,
                'file-owner-mode-or-size')
        raw = f.read(limit + 1)
        require(len(raw) <= limit, 'file-too-large')
        return raw


def unique_object(pairs):
    data = {}
    for k, v in pairs:
        require(k not in data, 'duplicate-json-key')
        data[k] = v
    return data


def decode(raw):
    data = json.loads(raw, object_pairs_hook=unique_object)
    require(isinstance(data, dict), 'json-object-required')
    return data


def render_json(data):
    return (json.dumps(data, indent=2, ensure_ascii=False) + '\n').encode()


def pi_outputs(models, settings, desired, profile):
    model = profile['model']
    config = decode(models) if models is not None else {}
    options = decode(settings) if settings is not None else {}
    providers = config.setdefault('providers', {})
    require(isinstance(providers, dict), 'pi-providers-invalid')
    want = desired['providers']['clover']
    require(want['baseUrl'] == ENDPOINT and want['api'] == 'openai-responses'
            and want['apiKey'] == '!/usr/bin/head -c 8192 ' + profile['credential_dir'] + '/clover.key'
            and [m['id'] for m in want['models']] == [model], 'pi-provider-declaration-invalid')
    require('clover' not in providers or providers['clover'] == want, 'pi-clover-provider-drift')
    require(options.get('defaultProvider', 'clover') == 'clover'
            and options.get('defaultModel', model) == model, 'pi-default-model-drift')
    providers['clover'] = want
    options.update(defaultProvider='clover', defaultModel=model)
    return (
        models if models is not None and decode(models) == config else render_json(config),
        settings if settings is not None and decode(settings) == options else render_json(options),
    )


def env_slot(raw):
    """Read only the managed slot. Treat duplicates and shell syntax as conflicts."""
    lines = (raw or b'').splitlines(keepends=True)
    hits = []
    for idx, line in enumerate(lines):
        m = ENV_LINE.fullmatch(line.rstrip(b'\r\n'))
        if m:
            v = m[1].strip()
            if len(v) >= 2 and v[:1] in (b'"', b"'") and v[-1:] == v[:1]:
                v = v[1:-1]
            require(KEY.fullmatch(v), 'hermes-clover-slot-invalid')
            hits.append((idx, v))
    require(len(hits) <= 1, 'hermes-clover-slot-duplicate')
    return hits[0][1] if hits else None


def append_env(raw, key):
    prior = env_slot(raw)
    if prior is not None:
        require(hmac.compare_digest(prior, key), 'clover-value-differs-no-rotation')
        return raw
    raw = raw or b''
    return raw + (b'\n' if raw and not raw.endswith(b'\n') else b'') + b'CLOVER_API_KEY=' + key + b'\n'


def hermes_verify(config, source, checker, profile):
    # Delegate the field semantics to the existing pinned Hermes adapter; never
    # replace routes of an installed gateway or adopt a divergent declaration.
    import types
    module = types.ModuleType('clover_hermes_models')
    exec(compile(checker, 'configure-models.py', 'exec'), module.__dict__)
    require(source['model']['default'] == profile['model'] and source['model']['provider'] == 'clover'
            and all(p['api'] == ENDPOINT and p['key_env'] == 'CLOVER_API_KEY'
                    for p in source['providers'].values()), 'hermes-provider-declaration-invalid')
    cfg = module.yaml_rt().load(config.decode())
    desired = module.desired(cfg, source)
    require(not module.changes(cfg, desired, source), 'hermes-model-declaration-drift')


def publish(fd, name, before, after, *, mode=0o600, group=None):
    if before == after:
        return False
    # Creation and replacement are both under the profile lock. Reject a
    # concurrent change from a writer not honoring that lock before publishing.
    temporary = '.clover-stage-' + os.urandom(16).hex()
    child = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=fd)
    try:
        with os.fdopen(child, 'wb') as f:
            if group is not None:
                os.fchown(f.fileno(), 0, group)
            os.fchmod(f.fileno(), mode)
            f.write(after)
            f.flush()
            os.fsync(f.fileno())
        require(read_file(fd, name, required=False, group=group, modes=(mode,)) == before, 'file-changed-during-apply')
        if before is None:
            os.link(temporary, name, src_dir_fd=fd, dst_dir_fd=fd, follow_symlinks=False)
        else:
            os.replace(temporary, name, src_dir_fd=fd, dst_dir_fd=fd)
    finally:
        try:
            os.unlink(temporary, dir_fd=fd)
        except FileNotFoundError:
            pass
    os.fsync(fd)
    require(read_file(fd, name, group=group, modes=(mode,)) == after, 'target-postflight-failed')
    return True


def remote(message, credential):
    ident, profile = message['id'], message['profile']
    if profile['engine'] == 'existing-pi':
        return existing(message, credential)
    host, engine, root, cred_dir = PILOTS[ident]
    require(os.geteuid() == 0 and socket.gethostname().split('.')[0] == host
            and (profile['host'], profile['engine'], profile['owner'], profile['profile_root'], profile.get('credential_dir'))
            == (host, engine, 'root', root, cred_dir), 'target-or-profile-mismatch')
    action = message['action']
    require(action in ('observe', 'apply'), 'action-invalid')
    source = decode(base64.b64decode(message['source'], validate=True))
    with ExitStack() as stack:
        fd = stack.enter_context(private_dir(root))
        cf = stack.enter_context(private_dir(cred_dir)) if cred_dir else fd
        if action == 'apply':
            lock = os.open('.clover-convergence.lock', os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600, dir_fd=cf)
            stack.callback(os.close, lock)
            s = os.fstat(lock)
            require(stat.S_ISREG(s.st_mode) and s.st_uid == 0 and stat.S_IMODE(s.st_mode) == 0o600
                    and s.st_nlink == 1, 'lock-owner-or-mode')
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if engine == 'pi':
            models = read_file(fd, 'models.json', required=False)
            settings = read_file(fd, 'settings.json', required=False)
            target = pi_outputs(models, settings, source, profile)
            present = read_file(cf, 'clover.key', required=False, limit=512)
            require(present is None or KEY.fullmatch(present), 'pi-clover-slot-invalid')
            observed = {'provider': 'conform' if target[0] == models else 'missing',
                        'selection': 'conform' if target[1] == settings else 'missing',
                        'credential': 'absent' if present is None else 'present-unverified',
                        'config_files': {'models': models is not None, 'settings': settings is not None}}
        else:
            config = read_file(fd, 'config.yaml')
            checker = base64.b64decode(message['checker'], validate=True)
            hermes_verify(config, source, checker, profile)
            env = read_file(fd, '.env', required=False)
            slot = env_slot(env)
            # Do not expose a fingerprint of Hermes's secret-bearing files.
            observed = {'provider': 'conform', 'selection': 'conform',
                        'credential': 'absent' if slot is None else 'present-unverified'}
        if action == 'observe':
            return observed
        require(observed == message['observed'], 'observed-state-changed')
        require(KEY.fullmatch(credential), 'clover-credential-invalid')
        if engine == 'pi':
            changed = credential_module.install_once(cf, credential, owner=0)
            changed |= publish(fd, 'models.json', models, target[0])
            changed |= publish(fd, 'settings.json', settings, target[1])
        else:
            changed = publish(fd, '.env', env, append_env(env, credential))
        return {'changed': bool(changed), 'credential': 'verified-equal-to-source', 'restart_performed': False}


def wrapper():
    try:
        raw = sys.stdin.buffer.read(2097153)
        require(len(raw) <= 2097152, 'payload-too-large')
        data, _, key = raw.partition(b'\n')
        print(json.dumps({'ok': True, 'result': remote(decode(data), key)}))
    except Exception as exc:
        code = str(exc) if type(exc) is ValueError and re.fullmatch('[a-z0-9-]{3,72}', str(exc)) else 'target-unverified'
        print(json.dumps({'ok': False, 'code': code}))
        sys.exit(2)

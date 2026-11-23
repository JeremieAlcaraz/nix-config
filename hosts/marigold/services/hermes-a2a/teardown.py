#!/usr/bin/env python3
"""Remove exactly the Hermes config/env keys the #906/#907 A2A recipe added (epic #905 closed).

Default is a plan; `--apply` writes with a private timestamped backup. Never restarts a gateway.
Only values equal to what settings.json declares are removed; anything else is left and reported.
"""
import argparse
import io
import json
from pathlib import Path
import os
import socket
import sys
import tempfile
import time

from ruamel.yaml import YAML

HERE = Path(__file__).resolve().parent


def _drop(config, path, expected=None):
    """Delete config[path] when present (and equal to expected, if given). Prunes empty parents."""
    parents, current = [], config
    for key in path[:-1]:
        if not isinstance(current, dict) or key not in current:
            return []
        parents.append((current, key))
        current = current[key]
    if not isinstance(current, dict) or path[-1] not in current:
        return []
    if expected is not None and current[path[-1]] != expected:
        raise ValueError(f'unexpected value, left in place: {".".join(path)}')
    del current[path[-1]]
    for parent, key in reversed(parents):
        if parent[key] == {}:
            del parent[key]
    return ['-' + '.'.join(path)]


def _remove_item(config, path, item):
    current = config
    for key in path:
        if not isinstance(current, dict) or key not in current:
            return []
        current = current[key]
    if isinstance(current, list) and item in current:
        current.remove(item)
        return [f'-{".".join(path)}[{item}]']
    return []


def render(role, text, settings):
    yaml = YAML()
    yaml.preserve_quotes = True
    config = yaml.load(text)
    if not isinstance(config, dict):
        raise ValueError('config not a mapping')
    desired = settings[role]
    changes = []
    if role == 'marigold':
        changes += _drop(config, ('gateway', 'platforms', 'a2a'))
        changes += _drop(config, ('platform_toolsets', 'a2a'))
        changes += _drop(config, ('known_plugin_toolsets', 'a2a'))
        changes += _drop(config, ('approvals', 'deny'), desired['approvals']['deny'])
        changes += _remove_item(config, ('plugins', 'enabled'), 'codex-smoke')
    else:
        changes += _drop(config, ('a2a_agents', 'marigold'))
        changes += _remove_item(config, ('platform_toolsets', 'telegram'), 'a2a')
    if not changes:
        return text, []
    out = io.StringIO()
    yaml.dump(config, out)
    return out.getvalue(), changes


def strip_env(text, keys):
    lines = text.splitlines()
    kept = [l for l in lines if not ('=' in l and not l.lstrip().startswith('#')
                                     and l.split('=', 1)[0].strip() in keys)]
    removed = sorted({l.split('=', 1)[0].strip() for l in lines} & set(keys))
    return '\n'.join(kept) + '\n', removed


def _write(path, original, result, tag):
    stamp = time.strftime('%Y%m%dT%H%M%SZ', time.gmtime())
    backup = path.with_name(f'{path.name}.before-{tag}-{stamp}')
    fd = os.open(backup, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, 'w') as handle:
        handle.write(original)
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=f'.{path.name}.')
    with os.fdopen(fd, 'w') as handle:
        handle.write(result)
    os.chmod(tmp, path.stat().st_mode & 0o777)
    os.replace(tmp, path)
    return backup


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('role', choices=('marigold', 'hyacinth'))
    parser.add_argument('--apply', action='store_true')
    args = parser.parse_args()
    if socket.gethostname().split('.')[0].lower() != args.role:
        sys.exit('Refusing: target hostname mismatch.')
    settings = json.loads((HERE / 'settings.json').read_text())
    home = Path.home() / '.hermes'
    env_keys = (list(settings['marigold_env']) + ['A2A_PEER_TOKENS'] if args.role == 'marigold'
                else ['HERMES_A2A_MARIGOLD_TOKEN'])
    try:
        cfg = home / 'config.yaml'
        original = cfg.read_text()
        result, changes = render(args.role, original, settings)
        env = home / '.env'
        env_original = env.read_text()
        env_result, removed = strip_env(env_original, env_keys)
    except ValueError as exc:
        sys.exit(f'Refusing: {exc}' if type(exc) is ValueError else 'Refusing: invalid configuration')
    print('config.yaml: ' + (', '.join(changes) if changes else 'nothing to remove'))
    print('.env: ' + (', '.join(f'-{k}' for k in removed) if removed else 'nothing to remove'))
    if args.apply:
        if changes:
            _write(cfg, original, result, 'a2a-teardown')
        if removed:
            _write(env, env_original, env_result, 'a2a-teardown')
        print('Applied; private backups written; restart needed' if changes or removed else 'No change')
    else:
        print('Plan only')


if __name__ == '__main__':
    main()

#!/usr/bin/env python3
"""Render the #906 Hermes config delta. Production inputs stay on their host."""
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


def merge(dst, desired, prefix='', superseded=None):
    """Add absent values, accept matching values, refuse unrelated existing overrides.

    `superseded` maps a dotted label to values this recipe previously managed; only those
    exact values may be replaced (e.g. the #906 A2A timeout 120 -> 300 for #907)."""
    superseded = superseded or {}
    changes = []
    for key, value in desired.items():
        label = prefix + key
        if key not in dst:
            dst[key] = value
            changes.append(label)
        elif isinstance(value, dict) and isinstance(dst[key], dict):
            changes.extend(merge(dst[key], value, label + '.', superseded))
        elif dst[key] != value and dst[key] in superseded.get(label, []):
            dst[key] = value
            changes.append(label)
        elif (isinstance(value, list) and isinstance(dst[key], list)
              and dst[key] != value and set(dst[key]) <= set(value)):
            # A managed list may only grow (e.g. #907 adds browser-use); never drop a host addition.
            dst[key] = value
            changes.append(label)
        elif dst[key] != value:
            raise ValueError(f'existing override: {label}')
    return changes


def append_once(config, path, item, *, required=False):
    current = config
    for key in path[:-1]:
        if required and key not in current:
            raise ValueError(f'missing explicit settings: {".".join(path)}')
        current = current.setdefault(key, {})
        if not isinstance(current, dict):
            raise ValueError(f'not a mapping: {key}')
    if required and path[-1] not in current:
        raise ValueError(f'missing explicit settings: {".".join(path)}')
    values = current.setdefault(path[-1], [])
    if not isinstance(values, list) or not all(isinstance(v, str) for v in values):
        raise ValueError(f'not a string list: {".".join(path)}')
    if item in values:
        return []
    values.append(item)
    return ['.'.join(path)]


def render(role, text, settings):
    yaml = YAML()
    yaml.preserve_quotes = True
    config = yaml.load(text)
    if not isinstance(config, dict):
        raise ValueError('config not a mapping')
    if role == 'marigold':
        # Hermes also accepts top-level platforms and an A2A legacy section.
        for name, value in (('platforms.a2a', (config.get('platforms') or {}).get('a2a')),
                            ('a2a', config.get('a2a'))):
            if value is not None:
                raise ValueError(f'existing override: {name}')
        if 'codex-smoke' in (config.get('plugins') or {}).get('disabled', []):
            raise ValueError('codex-smoke explicitly disabled')
        changes = merge(config, settings[role], superseded=settings.get('superseded', {}).get(role))
        changes += append_once(config, ('plugins', 'enabled'), 'codex-smoke')
    else:
        changes = merge(config, settings[role], superseded=settings.get('superseded', {}).get(role))
        changes += append_once(config, ('platform_toolsets', 'telegram'), 'a2a', required=True)
    if not changes:
        return text, []
    out = io.StringIO()
    yaml.dump(config, out)
    return out.getvalue(), changes


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('role', choices=('marigold', 'hyacinth'))
    parser.add_argument('--apply', action='store_true', help='write with a private timestamped backup')
    args = parser.parse_args()
    if socket.gethostname().split('.')[0].lower() != args.role:
        sys.exit('Refusing: target hostname mismatch.')
    path = Path.home() / '.hermes/config.yaml'
    try:
        settings = json.loads((HERE / 'settings.json').read_text())
        original = path.read_text()
        result, changes = render(args.role, original, settings)
        if args.apply and changes:
            stamp = time.strftime('%Y%m%dT%H%M%SZ', time.gmtime())
            backup = path.with_name(f'{path.name}.before-a2a-906-{stamp}')
            fd = os.open(backup, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            with os.fdopen(fd, 'w') as handle:
                handle.write(original)
            fd, tmp = tempfile.mkstemp(dir=path.parent, prefix='.config.yaml.')
            with os.fdopen(fd, 'w') as handle:
                handle.write(result)
            os.chmod(tmp, path.stat().st_mode & 0o777)
            os.replace(tmp, path)
            print(f'Applied: {", ".join(changes)}; backup {backup}; restart needed')
            return
    except ValueError as exc:
        # YAML errors can include an excerpt of the private input.
        message = str(exc) if type(exc) is ValueError else 'invalid configuration'
        sys.exit(f'Refusing: {message}')
    except Exception:
        sys.exit('Refusing: cannot read or render configuration.')
    print('Plan only: ' + (', '.join(changes) if changes else 'no configuration change'))


if __name__ == '__main__':
    main()

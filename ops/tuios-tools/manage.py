#!/usr/bin/env python3
"""Construit et installe les outils tuios-tools épinglés dans release.json.

  plan              ce qui serait construit et installé, sans rien toucher
  build             construit la révision épinglée et vérifie les empreintes
  install <host>    construit si besoin, puis installe sur l'hôte
  check <host>      compare les binaires installés aux empreintes
  pin               (après un changement de révision) affiche les empreintes

Un hôte « managed: home-manager » (Marigold) est construit par Nix depuis la même
révision et le vendorHash de release.json : darwin-rebuild l'installe, check
vérifie seulement que les liens pointent vers le store et la version.
"""
import argparse
import hashlib
import json
import os
import shlex
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
RELEASE = json.loads((HERE / 'release.json').read_text())
CACHE = Path.home() / '.cache' / 'infra' / 'tuios-tools' / RELEASE['rev']


def sha256(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def source_tree(dest):
    checkout = Path(os.path.expanduser(RELEASE['checkout']))
    if not checkout.is_dir():
        subprocess.run(['git', 'clone', '-q', RELEASE['repo'], str(checkout)], check=True)
    if subprocess.run(['git', '-C', str(checkout), 'cat-file', '-e', RELEASE['rev'] + '^{commit}'],
                      capture_output=True).returncode != 0:
        subprocess.run(['git', '-C', str(checkout), 'fetch', '-q', 'origin'], check=True)
    archive = subprocess.run(['git', '-C', str(checkout), 'archive', '--format=tar', RELEASE['rev']],
                             check=True, capture_output=True).stdout
    with tempfile.TemporaryFile() as handle:
        handle.write(archive)
        handle.seek(0)
        with tarfile.open(fileobj=handle) as tar:
            tar.extractall(dest, filter='data')


def build(verify=True):
    """Binaires de la révision épinglée, dans le cache. Refuse une empreinte différente."""
    missing = [(p, t) for p in RELEASE['sha256'] for t in RELEASE['tools'] if not (CACHE / p / t).is_file()]
    if missing:
        with tempfile.TemporaryDirectory() as tmp:
            source_tree(tmp)
            for platform, tool in missing:
                goos, goarch = platform.split('-')
                out = CACHE / platform / tool
                out.parent.mkdir(parents=True, exist_ok=True)
                env = dict(os.environ, GOOS=goos, GOARCH=goarch, CGO_ENABLED='0', GOFLAGS='-mod=readonly')
                subprocess.run(['go', 'build', '-trimpath', '-ldflags',
                                '-s -w -X main.version=' + RELEASE['rev'][:7],
                                '-o', str(out), './cmd/' + tool], cwd=tmp, env=env, check=True)
    if verify:
        for platform, pins in RELEASE['sha256'].items():
            for tool in RELEASE['tools']:
                got = sha256(CACHE / platform / tool)
                if got != pins.get(tool):
                    sys.exit(f'empreinte différente pour {platform}/{tool} : {got} (go {go_version()} ; '
                             f'release.json attend go {RELEASE["go"]})')
    return CACHE


def go_version():
    out = subprocess.run(['go', 'env', 'GOVERSION'], capture_output=True, text=True).stdout.strip()
    return out.removeprefix('go')


def host(name):
    try:
        return RELEASE['hosts'][name]
    except KeyError:
        sys.exit(f'hôte inconnu : {name} (connus : {", ".join(RELEASE["hosts"])})')


def remote(h, script, data=None):
    return subprocess.run(['ssh', '-o', 'BatchMode=yes', h['ssh'], script], input=data,
                          capture_output=True, check=False)


def install(name):
    h = host(name)
    if h.get('blocked'):
        sys.exit(f'{name} bloqué : {h["blocked"]}')
    if h.get('managed'):
        sys.exit(f'{name} géré par {h["managed"]} ({h["module"]}) : lancer darwin-rebuild switch')
    cache = build()
    pins = RELEASE['sha256'][h['platform']]
    for tool in RELEASE['tools']:
        binary = cache / h['platform'] / tool
        target = h['dir'] + '/' + tool
        if 'ssh' not in h:
            dest = Path(os.path.expanduser(target))
            dest.parent.mkdir(parents=True, exist_ok=True)
            tmp = dest.with_name('.' + tool + '.next')
            tmp.write_bytes(binary.read_bytes())
            tmp.chmod(0o755)
            os.replace(tmp, dest)
        else:
            tmp = shlex.quote(target + '.next')
            script = (f'set -e; mkdir -p {shlex.quote(h["dir"])}; cat > {tmp}; chmod 755 {tmp}; '
                      f'test "$(sha256sum {tmp} | cut -d" " -f1)" = {pins[tool]}; '
                      f'mv -f {tmp} {shlex.quote(target)}')
            result = remote(h, script, binary.read_bytes())
            if result.returncode != 0:
                sys.exit(f'{name}/{tool} : installation refusée ({result.stderr.decode().strip()[:200]})')
        print(f'{name}: {tool} installé')
    return check(name)


def installed(name):
    h = host(name)
    if 'ssh' not in h:
        out = {}
        for tool in RELEASE['tools']:
            path = Path(os.path.expanduser(h['dir'] + '/' + tool))
            out[tool] = sha256(path) if path.is_file() else None
        return out
    paths = ' '.join(shlex.quote(h['dir'] + '/' + t) for t in RELEASE['tools'])
    result = remote(h, f'for f in {paths}; do if [ -f "$f" ]; then sha256sum "$f"; else echo "- $f"; fi; done')
    if result.returncode != 0:
        sys.exit(f'{name} injoignable : {result.stderr.decode().strip()[:200]}')
    out = {}
    for line in result.stdout.decode().splitlines():
        digest, path = line.split(None, 1)
        out[Path(path).name] = None if digest == '-' else digest
    return out


def check_managed(name, h):
    bad = 0
    for tool in RELEASE['tools']:
        path = Path(os.path.expanduser(h['dir'] + '/' + tool))
        target = os.path.realpath(path)
        version = subprocess.run([str(path), '--version'], capture_output=True, text=True).stdout.strip() \
            if path.exists() else ''
        ok = target.startswith('/nix/store/') and RELEASE['rev'][:7] in version
        bad += not ok
        print(f'{name}: {tool} ' + ('ok' if ok else f'différent ({target}, version {version or "?"})'))
    return 1 if bad else 0


def check(name):
    h = host(name)
    if h.get('blocked'):
        print(f'{name}: bloqué ({h["blocked"]})')
        return 0
    if h.get('managed'):
        return check_managed(name, h)
    pins = RELEASE['sha256'][h['platform']]
    bad = 0
    for tool, digest in installed(name).items():
        state = 'ok' if digest == pins[tool] else ('absent' if digest is None else 'différent')
        bad += state != 'ok'
        print(f'{name}: {tool} {state}')
    return 1 if bad else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('phase', choices=['plan', 'build', 'install', 'check', 'pin'])
    parser.add_argument('host', nargs='?')
    args = parser.parse_args()
    if args.phase == 'plan':
        print(f'révision {RELEASE["rev"]} (go {RELEASE["go"]}), outils : {", ".join(RELEASE["tools"])}')
        for name, h in RELEASE['hosts'].items():
            where = h.get('ssh', 'local')
            where = f'{h["managed"]} ({h["module"]})' if h.get('managed') else where
            print(f'  {name}: {h["platform"]} → {where}:{h["dir"]}' + (f'  [bloqué : {h["blocked"]}]' if h.get('blocked') else ''))
        return 0
    if args.phase == 'build':
        build()
        print(f'construit et vérifié : {CACHE}')
        return 0
    if args.phase == 'pin':
        cache = build(verify=False)
        pins = {p: {t: sha256(cache / p / t) for t in RELEASE['tools']} for p in RELEASE['sha256']}
        print(json.dumps({'go': go_version(), 'sha256': pins}, indent=2))
        return 0
    if not args.host:
        parser.error('hôte requis')
    return install(args.host) if args.phase == 'install' else check(args.host)


if __name__ == '__main__':
    sys.exit(main())

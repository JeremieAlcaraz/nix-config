#!/usr/bin/env python3
"""Pi global et socle partagé épinglés dans release.json (infra#867).

  plan                 hors ligne : pins, release attendue, cibles et comptes
  build                construit le socle depuis la révision agents épinglée
  pin                  construit sans vérifier et affiche l'empreinte à recopier
  apply <cible>        installe la release si absente, bascule, configure les comptes
  check <cible>        lecture seule : drift de la release, du lanceur et des comptes
  rollback <cible>     rebascule sur la release précédente conservée

Cibles : hosts/<host>/capabilities.yaml (pi_account) pour un host durable,
ancien pi.json en repli si aucune déclaration, test-targets.json pour un conteneur temporaire. Aucune opération ne redémarre un agent ni ne supprime une
release ; une opération incertaine n'est jamais rejouée automatiquement.
"""
import argparse
import hashlib
import io
import json
import os
import shlex
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
BUILDER = 'agents/harness/pi/base/build.py'


def load_release(path: Path) -> dict:
    release = json.loads(path.read_text())
    lock = hashlib.sha256((HERE / 'runtime/package-lock.json').read_bytes()).hexdigest()
    pins = json.dumps([release['pi'], release['node'], release['agents']['rev'], release['base_build_sha256'], lock], sort_keys=True)
    release['release_id'] = (f'pi-{release["pi"]}-node-{release["node"]["version"]}-agents-{release["agents"]["rev"][:12]}-'
                              + hashlib.sha256(pins.encode()).hexdigest()[:8])
    return release


def targets() -> dict:
    found = {}
    for path in [HERE / 'test-targets.json', *sorted(REPO.glob('hosts/*/pi.json'))]:
        if path.is_file():
            for name, target in json.loads(path.read_text()).items():
                if name in found:
                    sys.exit(f'cible {name} déclarée deux fois')
                found[name] = dict(target, source=str(path.relative_to(REPO)))
    # Import différé : l'adaptateur n'installe rien, il projette les déclarations.
    import importlib.util
    spec = importlib.util.spec_from_file_location('workspace_fleet', REPO / 'ops/remote-workspace/fleet.py')
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    for name, target in module.pi_targets(REPO).items():
        if name in found:
            sys.exit(f'cible {name} déclarée deux fois (capabilities.yaml / pi.json)')
        found[name] = target
    return found


def build(release: dict, verify: bool = True) -> Path:
    """Socle construit par le build.py de la révision agents épinglée, depuis git archive."""
    rev = release['agents']['rev']
    cache = Path.home() / '.cache/infra/pi' / rev
    checkout = Path(os.path.expanduser(release['agents']['checkout']))
    git = ['git', '-C', str(checkout)]
    if subprocess.run(git + ['cat-file', '-e', rev + '^{commit}'], capture_output=True).returncode:
        subprocess.run(git + ['fetch', '-q', 'origin'], check=True)
    remote_branches = subprocess.run(git + ['branch', '-r', '--contains', rev], capture_output=True, text=True, check=True).stdout
    if not remote_branches.strip():
        sys.exit(f'révision agents {rev} absente du remote : publier avant de distribuer')
    if not (cache / 'base/build.json').is_file():
        cache.mkdir(parents=True, exist_ok=True)
        if (cache / 'base').exists():
            sys.exit(f'construction partielle {cache / "base"} : examiner et retirer')
        with tempfile.TemporaryDirectory() as tmp:
            # Seulement le constructeur et les ressources qu'il sélectionne à cette révision.
            resources = json.loads(subprocess.run(git + ['show', rev + ':harness/pi/base/resources.json'],
                                                  check=True, capture_output=True).stdout)
            selected = ['harness/pi/base', *(p for kind in resources.values() for p in kind)]
            archive = subprocess.run(git + ['archive', '--format=tar', rev, '--', *selected], check=True, capture_output=True).stdout
            # tar système : Python 3.9 (shell des recettes just) n'a pas le filtre tarfile.
            subprocess.run(['tar', '-x', '-C', tmp], input=archive, check=True)
            builder = Path(tmp) / 'harness/pi/base/build.py'
            subprocess.run([sys.executable, '-I', str(builder), str(cache / 'base')], check=True, capture_output=True)
            (cache / 'build.py').write_bytes(builder.read_bytes())
    # Le cache local est relu à chaque usage : tout fichier doit encore correspondre à build.json.
    files = json.loads((cache / 'base/build.json').read_text())['files']
    for rel, digest in files.items():
        if hashlib.sha256((cache / 'base' / rel).read_bytes()).hexdigest() != digest:
            sys.exit(f'cache {cache / "base" / rel} modifié : retirer {cache} puis reconstruire')
    got = hashlib.sha256((cache / 'base/build.json').read_bytes()).hexdigest()
    if verify and got != release['base_build_sha256']:
        sys.exit(f'build.json du socle {got} ≠ pin {release["base_build_sha256"]} (lancer pin)')
    return cache


def bundle(release: dict, target: dict, full: bool) -> bytes:
    manifest = {k: release[k] for k in ['release_id', 'pi', 'node', 'base_build_sha256', 'expected_skills']}
    manifest.update(agents_rev=release['agents']['rev'], accounts=target['accounts'])
    files = {'remote.py': (HERE / 'remote.py').read_bytes()}
    if full:
        cache = build(release)
        # Le constructeur déduit sa racine de son chemin : garder sa place dans agents.
        files[BUILDER] = (cache / 'build.py').read_bytes()
        manifest['build_py_sha256'] = hashlib.sha256(files[BUILDER]).hexdigest()
        for name in ['package.json', 'package-lock.json']:
            files['runtime/' + name] = (HERE / 'runtime' / name).read_bytes()
        base = io.BytesIO()
        with tarfile.open(fileobj=base, mode='w') as tar:
            tar.add(cache / 'base', arcname='.', filter=lambda t: (setattr(t, 'uid', 0), setattr(t, 'gid', 0),
                                                                  setattr(t, 'uname', 'root'), setattr(t, 'gname', 'root'), t)[-1])
        files['base.tar'] = base.getvalue()
    files['manifest.json'] = json.dumps(manifest, indent=2).encode()
    out = io.BytesIO()
    with tarfile.open(fileobj=out, mode='w') as tar:
        for name, data in files.items():
            info = tarfile.TarInfo(name)
            info.size, info.mode = len(data), 0o644
            tar.addfile(info, io.BytesIO(data))
    return out.getvalue()


def remote(name: str, target: dict, phase: str, data: bytes) -> int:
    script = ('d=$(mktemp -d) && trap \'rm -rf "$d"\' EXIT && tar -x -C "$d" && '
              f'python3 -I "$d/remote.py" {shlex.quote(phase)} --bundle "$d"')
    print(f'{name} ({target["source"]}) : {phase}', flush=True)
    return subprocess.run([*target['ssh'], script], input=data).returncode


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('phase', choices=['plan', 'build', 'pin', 'apply', 'check', 'rollback'])
    parser.add_argument('target', nargs='?')
    parser.add_argument('--release', type=Path, default=HERE / 'release.json', help='autre fichier de pins (test de mise à jour)')
    args = parser.parse_args()
    release = load_release(args.release)
    if args.phase == 'plan':
        print(f'release {release["release_id"]}')
        print(f'  Pi {release["pi"]}, Node {release["node"]["version"]}, agents {release["agents"]["rev"]}')
        print(f'  socle build.json {release["base_build_sha256"]}, {len(release["expected_skills"])} skills attendus')
        for name, target in targets().items():
            users = ', '.join(a['user'] + ':' + a.get('agent_dir', '~/.pi/agent') for a in target['accounts'])
            print(f'  {name} ({target["source"]}) via {" ".join(target["ssh"])} → /opt/infra/pi, /usr/local/bin/pi ; comptes {users}')
        return 0
    if args.phase in ('build', 'pin'):
        cache = build(release, verify=args.phase == 'build')
        print(f'{cache / "base"}\nbuild.json {hashlib.sha256((cache / "base/build.json").read_bytes()).hexdigest()}')
        return 0
    if not args.target:
        parser.error('cible requise')
    known = targets()
    if args.target not in known:
        sys.exit(f'cible inconnue : {args.target} (connues : {", ".join(known)})')
    return remote(args.target, known[args.target], args.phase, bundle(release, known[args.target], args.phase == 'apply'))


if __name__ == '__main__':
    sys.exit(main())

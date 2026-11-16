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
import re
import select
import shlex
import time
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


def manifest_for(release: dict, target: dict) -> dict:
    manifest = {k: release[k] for k in ['release_id', 'pi', 'node', 'base_build_sha256', 'expected_skills']}
    lock = json.loads((HERE / 'runtime/package-lock.json').read_text())
    package = 'node_modules/@earendil-works/pi-coding-agent'
    manifest.update(agents_rev=release['agents']['rev'],
                    accounts=[dict(a, agent_dir=a.get('agent_dir', '~/.pi/agent')) for a in target['accounts']],
                    cli_path='runtime/' + package + '/' + lock['packages'][package]['bin']['pi'])
    return manifest


def bundle(release: dict, target: dict, full: bool) -> bytes:
    manifest = manifest_for(release, target)
    files = {'remote.py': (HERE / 'remote.py').read_bytes(),
             'convergence_core.py': (REPO / 'ops/remote-workspace/convergence.py').read_bytes()}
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


class ConvergenceError(ValueError):
    pass


def protocol():
    import importlib.util
    path = REPO / 'ops/remote-workspace/convergence.py'
    spec = importlib.util.spec_from_file_location('controller_protocol', path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def source_fingerprint(name, target, release):
    """Sources pertinentes à cette cible ; jamais le reste de la flotte ni les docs."""
    files = [HERE / n for n in ('manage.py', 'remote.py', 'convergence.py', 'release.json',
                                'runtime/package.json', 'runtime/package-lock.json')]
    files += [REPO / 'ops/remote-workspace' / n for n in ('fleet.py', 'convergence.py', 'catalogue.json')]
    files += sorted((REPO / 'schemas/remote-workspace').glob('*.json'))
    files += [REPO / 'hosts' / name / n for n in ('inventory.yaml', 'capabilities.yaml', 'pi.json')]
    files += sorted((REPO / 'hosts' / name / 'agents').glob('*.yaml'))
    return protocol().digest({'target': name, 'transport': target, 'manifest': manifest_for(release, target),
                              'sources': {str(p.relative_to(REPO)): hashlib.sha256(p.read_bytes()).hexdigest()
                                          for p in files if p.is_file()}})


def control_program():
    """Code de contrôle fixe ; aucun artefact Pi/Node/socle dans cette sonde."""
    sources = [('infra_convergence', REPO / 'ops/remote-workspace/convergence.py'),
               ('infra_pi_remote', HERE / 'remote.py'), ('infra_pi_convergence', HERE / 'convergence.py')]
    program = 'import sys, types\n'
    for name, path in sources:
        program += (f'm = types.ModuleType({name!r}); m.__file__ = {str(path.name)!r}\n'
                    f'sys.modules[{name!r}] = m\nexec(compile({path.read_text()!r}, m.__file__, "exec"), m.__dict__)\n')
    return program + 'raise SystemExit(sys.modules["infra_pi_convergence"].main())\n'


def converge(name, target, release, phase, expected=None):
    core = protocol()
    source = source_fingerprint(name, target, release)
    if expected is not None:
        core.valid_plan(expected)
        core.require(expected['host'] == name and expected['source_sha256'] == source, 'stale-plan-sources-or-target')
    request = {'host': name, 'phase': phase, 'manifest': manifest_for(release, target),
               'source_sha256': source, 'expected_sha256': expected['sha256'] if expected else None}
    # Avec un plan approuvé, le besoin d'artefact est connu : le construire avant de
    # verrouiller la cible. Sans plan, la cible borne l'attente (CONTROLLER_TIMEOUT).
    prepared = None
    if phase == 'apply' and expected and any(o['action'] == 'install' for o in expected['operations']):
        prepared = bundle(release, target, True)
    command = 'python3 -I -c ' + shlex.quote(control_program())
    proc = subprocess.Popen([*target['ssh'], command], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.DEVNULL)
    buffer = bytearray()
    last_plan = None

    def send(data):
        # Écriture bornée aussi : une connexion perdue ne bloque pas le contrôleur indéfiniment.
        os.set_blocking(proc.stdin.fileno(), False)
        end = time.monotonic() + 600
        offset = 0
        while offset < len(data):
            if not select.select([], [proc.stdin], [], max(0, end - time.monotonic()))[1]:
                raise ConvergenceError('transport-timeout')
            offset += os.write(proc.stdin.fileno(), data[offset:offset + 65536])

    def receive():
        end = time.monotonic() + 600
        while b'\n' not in buffer:
            if not select.select([proc.stdout], [], [], max(0, end - time.monotonic()))[0]:
                raise ConvergenceError('transport-timeout')
            data = os.read(proc.stdout.fileno(), 65536)
            if not data:
                raise ConvergenceError('transport-incomplete')
            buffer.extend(data)
            if len(buffer) > 2097152:
                raise ConvergenceError('response-too-large')
        line, _, rest = buffer.partition(b'\n')
        buffer[:] = rest
        value = json.loads(line)
        if value.get('event') == 'error':
            reason = value.get('reason')
            valid = isinstance(reason, str) and re.fullmatch(r'[a-z][a-z0-9-]{1,63}', reason)
            raise ConvergenceError('remote-refused-' + reason if valid else 'remote-refused-read-observed-plan')
        return value

    try:
        send(json.dumps(request).encode() + b'\n')
        first = receive()
        core.require(first['event'] == ('plan' if phase == 'plan' else 'ready'), 'invalid-protocol-event')
        last_plan = core.valid_plan(first['plan'])
        core.require(last_plan['host'] == name and last_plan['desired'] == request['manifest']
                     and last_plan['source_sha256'] == source, 'unexpected-remote-plan')
        if phase == 'plan':
            return last_plan
        core.require(not expected or expected['sha256'] == last_plan['sha256'], 'stale-observed-plan')
        data = (prepared or bundle(release, target, True)) if first['needs_bundle'] else b''
        core.require(source_fingerprint(name, target, release) == source, 'sources-changed-before-write')
        send(json.dumps({'action': 'continue', 'bytes': len(data)}).encode() + b'\n' + data)
        response = receive()
        core.require(response['event'] == 'result', 'invalid-result-event')
        value = response['result']
        core.require(value['api_version'] == core.API and value['kind'] == 'Result'
                     and value['host'] == name and value['plan_sha256'] == last_plan['sha256'], 'invalid-result')
        return value
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as exc:
        # Codes littéraux uniquement ; jamais le texte d'une exception système ou distante.
        code = str(exc) if isinstance(exc, (ConvergenceError, core.Refused)) else 'transport-or-control-failed'
        if phase == 'apply' and last_plan:
            suffix = '' if code.endswith('-read-observed-plan') else '-read-observed-plan'
            return core.result(last_plan, 'unknown', code=code + suffix)
        raise ConvergenceError(code) from None
    finally:
        proc.stdin.close()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait(timeout=5)
        proc.stdout.close()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('phase', choices=['plan', 'build', 'pin', 'apply', 'check', 'rollback'])
    parser.add_argument('target', nargs='?')
    parser.add_argument('--release', type=Path, default=HERE / 'release.json', help='autre fichier de pins (test de mise à jour)')
    parser.add_argument('--observed', action='store_true', help='plan Pi observé sur une cible explicite')
    parser.add_argument('--plan-file', type=Path, help='plan observé approuvé à relire avant apply')
    args = parser.parse_args()
    if args.observed and args.phase != 'plan' or args.plan_file and args.phase != 'apply':
        parser.error('--observed réservé au plan ; --plan-file réservé à apply')
    release = load_release(args.release)
    if args.phase == 'plan' and args.observed:
        if not args.target or args.target not in targets():
            parser.error('cible Pi explicite connue requise pour le plan observé')
        value = converge(args.target, targets()[args.target], release, 'plan')
        print(json.dumps(value, ensure_ascii=False, indent=2))
        return 2 if value['blocked'] else 0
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
    if args.phase == 'apply':
        expected = json.loads(args.plan_file.read_text()) if args.plan_file else None
        value = converge(args.target, known[args.target], release, 'apply', expected)
        print(json.dumps(value, ensure_ascii=False, indent=2))
        return 0 if value['state'] in ('changed', 'unchanged') else 2
    return remote(args.target, known[args.target], args.phase, bundle(release, known[args.target], False))


if __name__ == '__main__':
    try:
        sys.exit(main())
    except ConvergenceError as exc:
        sys.exit(f'Convergence refusée ({exc}) ; consulter un nouveau plan observé avant toute reprise.')
    except (ValueError, OSError, subprocess.SubprocessError):
        sys.exit('Convergence refusée ; consulter un nouveau plan observé avant toute reprise.')

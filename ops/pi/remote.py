#!/usr/bin/env python3
"""Côté machine : installe, vérifie ou rétablit le Pi global et le socle épinglés.

Lancé par manage.py avec un bundle (manifest.json, runtime/, base.tar, build.py).

  apply     prépare la release si absente, bascule current, lanceur, comptes
  check     lecture seule : release, empreintes, lanceur, comptes, chargement
  rollback  rebascule current sur previous (release vérifiée)

Ne redémarre aucun agent, ne supprime aucune release, ne lit ni sessions ni
credentials. Un état inattendu (staging partiel, lanceur étranger, empreinte
différente) arrête l'opération sans réparation automatique.
"""
from __future__ import annotations

import argparse
import fcntl
import hashlib
import io
import json
import os
import platform
import pwd
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
from contextlib import contextmanager
from pathlib import Path

MARKER = '# infra-managed: ops/pi (infra#867)'
PI_PACKAGE = 'node_modules/@earendil-works/pi-coding-agent'
BUILDER = 'agents/harness/pi/base/build.py'
ARCH = {'x86_64': 'x64', 'aarch64': 'arm64'}
ROOT = Path('/')


def paths(root: Path = ROOT) -> dict:
    home = root / 'opt/infra/pi'
    return {'root': root, 'state': root / 'var/lib/infra/host-capabilities',
            'home': home, 'releases': home / 'releases', 'current': home / 'current',
            'previous': home / 'previous', 'wrapper': root / 'usr/local/bin/pi',
            'entry': str(home / 'current' / 'base')}


class Refused(SystemExit):
    def __init__(self, message: str):
        super().__init__(f'refusé : {message}')


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open('rb') as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b''):
            h.update(chunk)
    return h.hexdigest()


def safe_extract(tar: tarfile.TarFile, dest: Path) -> None:
    """Extraction sans sortie de dest : filtre 'data' si présent, sinon validation équivalente.

    Debian 12 fournit Python 3.11.2, dont tarfile peut ne pas avoir le filtre (PEP 706).
    """
    if hasattr(tarfile, 'data_filter'):
        tar.extractall(dest, filter='data')
        return
    dest = dest.resolve()
    members = tar.getmembers()
    for m in members:
        target = (dest / m.name).resolve()
        if Path(m.name).is_absolute() or not target.is_relative_to(dest):
            raise Refused(f'archive : chemin sortant {m.name}')
        if not (m.isreg() or m.isdir() or m.issym() or m.islnk()):
            raise Refused(f'archive : type refusé {m.name}')
        if m.issym():
            link = Path(m.linkname)
            if link.is_absolute() or not (target.parent / link).resolve().is_relative_to(dest):
                raise Refused(f'archive : lien sortant {m.name}')
        if m.islnk() and not (dest / m.linkname).resolve().is_relative_to(dest):
            raise Refused(f'archive : lien dur sortant {m.name}')
        m.mode &= 0o755 if (m.isdir() or m.mode & 0o100) else 0o644
        m.uid = m.gid = 0
        m.uname = m.gname = 'root'
    tar.extractall(dest, members=members)


def verify_base(base: Path, prepared: bool = False) -> None:
    """Chaque fichier du socle correspond à build.json, sans fichier en plus ni en moins.

    prepared : release déjà installée ; les node_modules créés par --prepare-dependencies
    sous les dependencyRoots déclarés sont tolérés (couverts par tree_sha256 du reçu)."""
    build = json.loads((base / 'build.json').read_text())
    expected = build['files']
    found = {(Path(d) / f).relative_to(base).as_posix() for d, _, fs in os.walk(base) for f in fs} - {'build.json'}
    if prepared:
        prefixes = tuple(str(root).rstrip('/') + '/node_modules/' for root in build.get('dependencyRoots', []))
        found = {rel for rel in found if not (prefixes and rel.startswith(prefixes))}
    if found != set(expected):
        raise Refused(f'socle : fichiers en trop {sorted(found - set(expected))[:3]}, manquants {sorted(set(expected) - found)[:3]}')
    for rel, digest in expected.items():
        if (base / rel).is_symlink() or sha256(base / rel) != digest:
            raise Refused(f'socle : {rel} différent de build.json')


def tree_digest(root: Path) -> str:
    """Empreinte du contenu d'une release (chemins, types, modes, liens, fichiers), hors receipt."""
    h = hashlib.sha256()
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames.sort()
        for name in sorted(dirnames + filenames):
            path = Path(dirpath) / name
            rel = path.relative_to(root).as_posix()
            if rel == 'receipt.json':
                continue
            st = path.lstat()
            if path.is_symlink():
                h.update(f'L {rel} {os.readlink(path)}\n'.encode())
            elif path.is_dir():
                h.update(f'D {rel} {st.st_mode & 0o7777:o}\n'.encode())
            elif stat.S_ISREG(st.st_mode):
                h.update(f'F {rel} {st.st_mode & 0o7777:o} {sha256(path)}\n'.encode())
            else:
                raise Refused('type de fichier spécial dans une release')
    return h.hexdigest()


def run(args, **kw):
    kw.setdefault('timeout', 180)
    try:
        result = subprocess.run(args, capture_output=True, text=True, **kw)
    except subprocess.TimeoutExpired:
        raise TimeoutError('commande Pi expirée ; observer avant de reprendre') from None
    if result.returncode:
        raise Refused(f'{Path(args[0]).name} a échoué ({(result.stderr or result.stdout).strip()[-300:]})')
    return result.stdout.strip()


@contextmanager
def locked(p: dict):
    # Ordre unique, partagé par apply/rollback et le protocole observé : host puis Pi.
    from contextlib import ExitStack
    with ExitStack() as stack:
        for directory in (p['state'], p['home']):
            if directory.is_symlink():
                raise Refused('répertoire de gestion symbolique')
            directory.mkdir(parents=True, exist_ok=True)
            fd = os.open(directory / '.lock', os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
            handle = stack.enter_context(os.fdopen(fd, 'a'))
            try:
                fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                raise Refused('une autre opération sur ce host est en cours')
        yield


def sha_manifest(manifest):
    return hashlib.sha256(json.dumps(manifest, sort_keys=True).encode()).hexdigest()


def operation_journal(p):
    # Même journal pour les anciens points d'entrée ; le bundle de contrôle le fournit.
    import importlib.util
    module = sys.modules.get('infra_convergence')
    if module is None:
        local = Path(__file__).with_name('convergence_core.py')
        source = local if local.exists() else Path(__file__).resolve().parents[1] / 'remote-workspace/convergence.py'
        spec = importlib.util.spec_from_file_location('pi_journal', source)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
    journal = module.Journal(p['state'])
    head = journal.head()
    if head and head['event'] not in ('finished', 'reconciled'):
        raise Refused('opération précédente non confirmée ; préparer un nouveau plan observé')
    return journal


def cli(release: Path) -> Path:
    package = json.loads((release / 'runtime' / PI_PACKAGE / 'package.json').read_text())
    return release / 'runtime' / PI_PACKAGE / package['bin']['pi']


def wrapper_text(p: dict, release: Path) -> str:
    current = p['current']
    script = current / cli(release).relative_to(release)
    return f'#!/bin/sh\n{MARKER}\nexec {current}/node/bin/node {script} "$@"\n'


def guard_wrapper(p: dict) -> None:
    w = p['wrapper']
    if w.is_symlink() or (w.exists() and MARKER not in w.read_text(errors='replace')):
        raise Refused(f'{w} existe et n’est pas géré par ops/pi ; le retirer ou le migrer explicitement')


def verify_release(release: Path, release_id: str | None = None) -> dict:
    receipt_path = release / 'receipt.json'
    if not receipt_path.is_file():
        raise Refused(f'{release.name} sans receipt.json')
    receipt = json.loads(receipt_path.read_text())
    if release_id and receipt.get('release_id') != release_id:
        raise Refused(f'{release.name} : receipt pour {receipt.get("release_id")}')
    if tree_digest(release) != receipt.get('tree_sha256'):
        raise Refused(f'{release.name} : contenu modifié depuis l’installation (drift)')
    return receipt


def write_atomic(path: Path, text: str, mode: int, uid: int | None = None, gid: int | None = None) -> None:
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix='.' + path.name + '.')
    try:
        with os.fdopen(fd, 'w') as handle:
            handle.write(text)
        os.chmod(tmp, mode)
        if uid is not None:
            os.chown(tmp, uid, gid)
        os.replace(tmp, path)
    except BaseException:
        Path(tmp).unlink(missing_ok=True)
        raise


def set_link(link: Path, target: str) -> None:
    tmp = link.with_name('.' + link.name + '.next')
    tmp.unlink(missing_ok=True)
    tmp.symlink_to(target)
    os.replace(tmp, link)


def node_archive(manifest: dict) -> bytes:
    arch = ARCH.get(platform.machine())
    pins = manifest['node']['sha256']
    if arch not in pins:
        raise Refused(f'architecture {platform.machine()} non épinglée')
    version = manifest['node']['version']
    url = f'https://nodejs.org/dist/v{version}/node-v{version}-linux-{arch}.tar.xz'
    with urllib.request.urlopen(url, timeout=120) as response:
        data = response.read(80_000_000)
    if hashlib.sha256(data).hexdigest() != pins[arch]:
        raise Refused(f'empreinte Node différente pour {url}')
    return data


def smoke(p: dict, release: Path, manifest: dict, user: str | None = None) -> list[str]:
    """Charge le socle avec le SDK de la release, dans un agentDir temporaire (aucun état de compte lu)."""
    package = json.loads((release / 'runtime' / PI_PACKAGE / 'package.json').read_text())
    entry = release / 'runtime' / PI_PACKAGE / package['exports']['.']['import']
    script = ('const [entry,agentDir,cwd]=process.argv.slice(2);const m=await import("file://"+entry);'
              'const settingsManager=m.SettingsManager.create(cwd,agentDir,{projectTrusted:false});'
              'const l=new m.DefaultResourceLoader({cwd,agentDir,settingsManager,noExtensions:true,disabledBuiltinExtensions:["mcp"]});'
              'await l.reload();const s=l.getSkills();'
              'console.log(JSON.stringify({skills:s.skills.map(x=>x.name).sort(),diagnostics:s.diagnostics.length}));')
    with tempfile.TemporaryDirectory(prefix='pi-smoke-') as tmp:
        agent, cwd = Path(tmp, 'agent'), Path(tmp, 'cwd')
        agent.mkdir()
        cwd.mkdir()
        (Path(tmp) / 'smoke.mjs').write_text(script)
        (agent / 'settings.json').write_text(json.dumps({'packages': [str(release / 'base')]}))
        prefix = []
        if user:
            account = pwd.getpwnam(user)
            for path in [Path(tmp), agent, cwd, agent / 'settings.json', Path(tmp) / 'smoke.mjs']:
                os.chown(path, account.pw_uid, account.pw_gid)
            prefix = ['runuser', '-u', user, '--']
        env = ['env', '-i', f'HOME={tmp}', 'PATH=/usr/bin:/bin', f'PI_CODING_AGENT_DIR={agent}']
        out = run(prefix + env + [str(release / 'node/bin/node'), str(Path(tmp) / 'smoke.mjs'), str(entry), str(agent), str(cwd)])
        version = run(prefix + env + [str(release / 'node/bin/node'), str(cli(release)), '--version'])
        node_version = run(prefix + env + [str(release / 'node/bin/node'), '--version'])
    loaded = json.loads(out.splitlines()[-1])
    problems = []
    if node_version != 'v' + manifest['node']['version']:
        problems.append('version Node différente du pin')
    if version != manifest['pi']:
        problems.append(f'pi --version {version!r}')
    missing = sorted(set(manifest['expected_skills']) - set(loaded['skills']))
    if missing or loaded['diagnostics']:
        problems.append(f'skills manquants {missing}, diagnostics {loaded["diagnostics"]}')
    return problems


def stage(p: dict, bundle: Path, manifest: dict) -> Path:
    release_id = manifest['release_id']
    staging = p['releases'] / ('.stage-' + release_id)
    if staging.exists():
        raise Refused(f'staging partiel {staging} : examiner puis retirer manuellement avant de relancer')
    staging.mkdir(parents=True)
    staging.chmod(0o755)
    print(f'préparation {release_id}', flush=True)
    with tarfile.open(fileobj=io.BytesIO(node_archive(manifest)), mode='r:xz') as tar:
        safe_extract(tar, staging / '.node')
    (unpacked,) = list((staging / '.node').iterdir())
    unpacked.rename(staging / 'node')
    (staging / '.node').rmdir()
    node = staging / 'node/bin/node'
    if run([str(node), '--version']) != 'v' + manifest['node']['version']:
        raise Refused('version Node inattendue')
    env = dict(PATH=f'{node.parent}:/usr/bin:/bin', HOME=os.environ.get('HOME', '/root'))
    (staging / 'runtime').mkdir()
    for name in ['package.json', 'package-lock.json']:
        shutil.copyfile(bundle / 'runtime' / name, staging / 'runtime' / name)
    run(['npm', 'ci', '--ignore-scripts', '--omit=dev', '--no-audit', '--no-fund'], cwd=staging / 'runtime', env=env)
    version = run([str(node), str(cli(staging)), '--version'], env=env)
    if version != manifest['pi']:
        raise Refused(f'Pi installé {version}, attendu {manifest["pi"]}')
    with tarfile.open(bundle / 'base.tar') as tar:
        safe_extract(tar, staging / 'base')
    if sha256(staging / 'base/build.json') != manifest['base_build_sha256']:
        raise Refused('build.json du socle différent du pin')
    verify_base(staging / 'base')
    if sha256(bundle / BUILDER) != manifest['build_py_sha256']:
        raise Refused('build.py transmis altéré')
    # Préparation des dépendances du socle par le constructeur de la même révision agents.
    run([sys.executable, '-I', str(bundle / BUILDER), str(staging / 'base'), '--prepare-dependencies'], env=env)
    problems = smoke(p, staging, manifest)
    if problems:
        raise Refused('chargement du socle : ' + '; '.join(problems))
    receipt = {k: manifest[k] for k in ['release_id', 'pi', 'agents_rev', 'base_build_sha256']}
    receipt.update(node=manifest['node']['version'], tree_sha256=tree_digest(staging))
    (staging / 'receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')
    staging.rename(p['releases'] / release_id)
    return p['releases'] / release_id


def account_paths(account: dict, root: Path = ROOT) -> tuple[pwd.struct_passwd, Path]:
    user = pwd.getpwnam(account['user'])
    agent = account.get('agent_dir', '~/.pi/agent')
    agent = Path(user.pw_dir) / agent[2:] if agent.startswith('~/') else Path(agent)
    return user, root / agent.relative_to('/')


def configure_account(p: dict, account: dict, root: Path = ROOT) -> list[str]:
    """Ajoute l'entrée du socle aux packages du compte ; aucune autre clé ni fichier modifiés."""
    user, agent = account_paths(account, root)
    changes = []
    for directory in [agent.parent, agent]:
        if not directory.exists():
            directory.mkdir(mode=0o700)
            os.chown(directory, user.pw_uid, user.pw_gid)
            changes.append(f'{account["user"]}: {directory} créé')
    settings = agent / 'settings.json'
    if settings.is_symlink():
        raise Refused(f'{settings} est un lien ; configuration manuelle requise')
    data = json.loads(settings.read_text()) if settings.exists() else {}
    if not isinstance(data, dict) or not isinstance(data.get('packages', []), list):
        raise Refused(f'{settings} : objet JSON avec une liste packages attendu')
    if p['entry'] in data.get('packages', []):
        return changes
    data['packages'] = [*data.get('packages', []), p['entry']]
    st = settings.stat() if settings.exists() else None
    write_atomic(settings, json.dumps(data, indent=2) + '\n', st.st_mode & 0o777 if st else 0o600,
                 st.st_uid if st else user.pw_uid, st.st_gid if st else user.pw_gid)
    return changes + [f'{account["user"]}: socle ajouté à {settings}']


def switch(p: dict, release_id: str) -> list[str]:
    target = f'releases/{release_id}'
    current = p['current']
    if current.is_symlink() and os.readlink(current) == target:
        return []
    if current.exists() and not current.is_symlink():
        raise Refused(f'{current} n’est pas un lien')
    old = os.readlink(current) if current.is_symlink() else None
    if old:
        set_link(p['previous'], old)
    set_link(current, target)
    return [f'current → {release_id}' + (f' (previous → {Path(old).name})' if old else '')]


def ensure_wrapper(p: dict, release: Path) -> list[str]:
    text = wrapper_text(p, release)
    w = p['wrapper']
    if w.exists() and w.read_text() == text:
        if w.stat().st_mode & 0o7777 != 0o755:
            w.chmod(0o755)
            return [f'mode du lanceur {w} corrigé']
        return []
    w.parent.mkdir(parents=True, exist_ok=True)
    write_atomic(w, text, 0o755)
    return [f'lanceur {w} écrit']


def apply(bundle: Path, manifest: dict, p: dict) -> int:
    with locked(p):
        journal = operation_journal(p)
        guard_wrapper(p)
        import uuid
        run_id = uuid.uuid4().hex
        journal.record(run_id, 'started', sha_manifest(manifest), 'pi')
        release = p['releases'] / manifest['release_id']
        changes = []
        if release.exists():
            verify_release(release, manifest['release_id'])
        else:
            stage(p, bundle, manifest)
            changes.append(f'release {manifest["release_id"]} installée')
        changes += switch(p, manifest['release_id'])
        changes += ensure_wrapper(p, release)
        for account in manifest['accounts']:
            changes += configure_account(p, account, p['root'])
        verified = check(manifest, p)
        if verified == 0:
            journal.record(run_id, 'finished', sha_manifest(manifest))
    for line in changes or ['aucun changement']:
        print(line)
    return verified


def rollback(manifest: dict, p: dict) -> int:
    with locked(p):
        journal = operation_journal(p)
        guard_wrapper(p)
        if not p['previous'].is_symlink() or not p['current'].is_symlink():
            raise Refused('rollback impossible : current et previous doivent exister')
        previous, current = os.readlink(p['previous']), os.readlink(p['current'])
        verify_release(p['home'] / previous)
        import uuid
        run_id = uuid.uuid4().hex
        journal.record(run_id, 'started', sha_manifest(manifest), 'pi')
        set_link(p['current'], previous)
        set_link(p['previous'], current)
        ensure_wrapper(p, p['home'] / previous)
        print(f'current → {Path(previous).name} (previous → {Path(current).name})')
        journal.record(run_id, 'finished', sha_manifest(manifest))
    if Path(previous).name != manifest['release_id']:
        print('current diffère désormais du pin de release.json : corriger le pin ou réappliquer')
    return 0


def check(manifest: dict, p: dict) -> int:
    report = []

    def item(name, ok, detail=''):
        report.append(ok)
        print(f'{"ok " if ok else "DRIFT"} {name}' + (f' : {detail}' if detail else ''))

    current = p['current']
    expected = f'releases/{manifest["release_id"]}'
    if not current.is_symlink():
        item('current', False, 'absent')
        return 1
    item('current', os.readlink(current) == expected, os.readlink(current))
    release = p['home'] / os.readlink(current)
    try:
        receipt = verify_release(release)
        item('release intègre', True, f'Pi {receipt["pi"]}, Node {receipt["node"]}, agents {receipt["agents_rev"][:12]}')
        intact = True
    except Refused as error:
        item('release intègre', False, str(error))
        intact = False
    if p['previous'].is_symlink():
        previous = p['home'] / os.readlink(p['previous'])
        try:
            verify_release(previous)
            print(f'info  previous : {previous.name}')
        except Refused as error:
            item('previous', False, str(error))
    others = sorted(r.name for r in p['releases'].iterdir() if r.name not in {release.name, Path(os.readlink(p['previous'])).name if p['previous'].is_symlink() else ''})
    if others:
        print('info  autres releases conservées : ' + ', '.join(others))
    w = p['wrapper']
    item('lanceur', w.is_file() and w.read_text() == wrapper_text(p, release), str(w))
    for account in manifest['accounts']:
        user, agent = account_paths(account, p['root'])
        settings = agent / 'settings.json'
        try:
            data = json.loads(settings.read_text())
            configured = p['entry'] in data.get('packages', [])
        except (OSError, ValueError, AttributeError):
            configured = False
        owner = agent.is_dir() and agent.stat().st_uid == user.pw_uid
        item(f'{account["user"]} settings', configured and owner, str(settings))
        if not intact:
            continue
        problems = smoke(p, release, manifest, account['user'])
        item(f'{account["user"]} charge le socle', not problems, '; '.join(problems) or f'{len(manifest["expected_skills"])} skills, Pi {manifest["pi"]}')
    return 0 if all(report) else 1


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('phase', choices=['apply', 'check', 'rollback'])
    parser.add_argument('--bundle', type=Path, required=True)
    args = parser.parse_args()
    if os.geteuid() != 0:
        raise Refused('exécuter en root sur la machine cible')
    if sys.version_info < (3, 9):
        raise Refused('Python >= 3.9 requis')
    manifest = json.loads((args.bundle / 'manifest.json').read_text())
    p = paths()
    if args.phase == 'apply':
        return apply(args.bundle, manifest, p)
    if args.phase == 'rollback':
        return rollback(manifest, p)
    return check(manifest, p)


if __name__ == '__main__':
    sys.exit(main())

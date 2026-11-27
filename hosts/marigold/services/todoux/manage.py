#!/usr/bin/env python3
"""Build and inspect the Marigold Todoux app bundles without changing launchd."""
import argparse
import json
import os
import plistlib
import subprocess
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
HOST = HERE.parents[1]
ROOT = HOST.parents[1]
HOME = Path.home()
PREFIX = 'com.jeremiealcaraz.todoux'
BACKUP = 'com.jeremie.backup-marigold-essentials'
BACKUP_TEMPLATE = HOST / 'backups/marigold-essentials' / f'{BACKUP}.plist'
CTL = '/bin/launchctl'


def run(*args):
    subprocess.run(args, check=True)


def plist(path):
    return plistlib.loads(path.read_bytes())


def declarations(backup):
    if backup:
        data = plist(BACKUP_TEMPLATE)
        return [(1, data['Label'], data)]
    records = json.loads((HERE / 'agents.json').read_text())
    result = []
    for record in records:
        text = json.dumps(record['launchd']).replace('@HOME@', str(HOME)).replace('@INFRA@', str(ROOT))
        data = json.loads(text)
        result.append((record['id'], data['Label'], data))
    return result


def identity(backup):
    return ('Todoux Sauvegarde', PREFIX + '.backup') if backup else ('Todoux', PREFIX)


def bundled(backup, idx, data):
    _, identifier = identity(backup)
    label = identifier + f'.agent.{idx}'
    helper = f'TodouxAgent{idx}'
    executable, *args = data['ProgramArguments']
    if not Path(executable).is_absolute() or 'Program' in data:
        raise ValueError(f'Unexpected executable declaration: {label}')
    return label, executable, helper, dict(data, Label=label, BundleProgram=f'Contents/MacOS/{helper}',
                                          ProgramArguments=[helper, *args])


def build(output, backup):
    name, identifier = identity(backup)
    target = output / f'{name}.app'
    if target.exists() or target.is_symlink():
        raise ValueError(f'Refusing to replace {target}')
    with tempfile.TemporaryDirectory(dir=output) as tmp:
        stage = Path(tmp) / target.name
        contents = stage / 'Contents'
        for sub in ('MacOS', 'Resources', 'Library/LaunchAgents'):
            (contents / sub).mkdir(parents=True)
        (contents / 'Info.plist').write_bytes(plistlib.dumps(dict(
            CFBundleIdentifier=identifier, CFBundleName=name, CFBundleDisplayName=name,
            CFBundleExecutable='Todoux', CFBundleIconFile='Todoux.icns', CFBundlePackageType='APPL',
            CFBundleVersion='3', CFBundleShortVersionString='0.2', LSUIElement=True)))
        icons = Path(tmp) / 'Todoux.iconset'
        icons.mkdir()
        for size in (16, 32, 128, 256, 512):
            for scale in (1, 2):
                px = size * scale
                filename = f'icon_{size}x{size}' + ('@2x' if scale == 2 else '') + '.png'
                run('magick', HERE / 'todoux.png', '-resize', f'{px}x{px}', '-background', 'none',
                    '-gravity', 'center', '-extent', f'{px}x{px}', icons / filename)
        run('/usr/bin/iconutil', '-c', 'icns', icons, '-o', contents / 'Resources/Todoux.icns')
        run('/usr/bin/clang', '-fobjc-arc', '-framework', 'Foundation', '-framework', 'ServiceManagement',
            HERE / 'control.m', '-o', contents / 'MacOS/Todoux')
        for idx, _, data in declarations(backup):
            label, executable, helper, config = bundled(backup, idx, data)
            dest = contents / 'Library/LaunchAgents' / f'{label}.plist'
            dest.write_bytes(plistlib.dumps(config))
            run('/usr/bin/plutil', '-lint', dest)
            source = '#include <unistd.h>\nint main(int argc, char **argv) {\n'
            source += f'if (argc < 1) return 2; argv[0] = {json.dumps(executable)}; '
            source += 'execv(argv[0], argv); return 127; }\n'
            binary = contents / 'MacOS' / helper
            subprocess.run(['/usr/bin/clang', '-x', 'c', '-o', binary, '-'], input=source, text=True, check=True)
            run('/usr/bin/codesign', '--force', '--sign', '-', binary)
        run('/usr/bin/codesign', '--force', '--sign', '-', stage)
        run('/usr/bin/codesign', '--verify', '--deep', '--strict', stage)
        stage.rename(target)
    print(target)


def loaded(label):
    return subprocess.run([CTL, 'print', f'gui/{os.getuid()}/{label}'], capture_output=True).returncode == 0


def legacy_present(label):
    path = HOME / 'Library/LaunchAgents' / f'{label}.plist'
    return path.exists() or path.is_symlink() or loaded(label)


def install(backup, apply):
    name, _ = identity(backup)
    apps = HOME / 'Applications'
    target = apps / f'{name}.app'
    rows = [(legacy, *bundled(backup, idx, data)) for idx, legacy, data in declarations(backup)]
    if target.exists() or target.is_symlink():
        if target.is_symlink() or not all(
            not legacy_present(legacy) and loaded(label)
            and (target / 'Contents/Library/LaunchAgents' / f'{label}.plist').is_file()
            and plist(target / 'Contents/Library/LaunchAgents' / f'{label}.plist') == config
            for legacy, label, _, _, config in rows
        ):
            raise ValueError(f'{name}: existing installation differs; no automatic replacement')
        run('/usr/bin/codesign', '--verify', '--deep', '--strict', target)
        print(f'{name}: already installed; no changes')
        return
    for legacy, label, executable, _, config in rows:
        if legacy_present(legacy) or loaded(label):
            raise ValueError(f'{legacy}: existing agent; migrate separately to avoid running it twice')
        if not os.access(executable, os.X_OK):
            raise ValueError(f'{label}: executable unavailable: {executable}')
        print(f'{legacy} → {label}')
    if not apply:
        print('Dry run: no changes')
        return
    if subprocess.check_output(['/bin/hostname', '-s'], text=True).strip() != 'marigold':
        raise ValueError('Installation reserved for Marigold')
    if not apps.is_dir():
        raise ValueError('Create ~/Applications before installing')
    with tempfile.TemporaryDirectory(dir=apps) as workspace:
        build(Path(workspace), backup)
        stage = Path(workspace) / target.name
        if target.exists() or target.is_symlink() or any(legacy_present(legacy) or loaded(label) for legacy, label, *_ in rows):
            raise ValueError('Installation state changed during build')
        for _, _, _, _, config in rows:
            for key in ('StandardOutPath', 'StandardErrorPath'):
                if key in config:
                    Path(config[key]).parent.mkdir(parents=True, exist_ok=True)
        stage.rename(target)
    control = target / 'Contents/MacOS/Todoux'
    attempted = []
    try:
        for _, label, *_ in rows:
            attempted.append(label)
            run(control, 'register', label)
        if not all(loaded(label) for label in attempted):
            raise RuntimeError('Some agents were registered but could not be verified in launchd')
    except BaseException:
        for label in reversed(attempted):
            subprocess.run([control, 'unregister', label], check=False)
        print(f'Installation interrupted: bundle retained at {target}; inspect launchd before retrying')
        raise


def check():
    good = True
    for backup in (False, True):
        name, _ = identity(backup)
        assets = HOME / 'Applications' / f'{name}.app' / 'Contents/Library/LaunchAgents'
        for idx, legacy, data in declarations(backup):
            label, _, _, expected = bundled(backup, idx, data)
            path = assets / (label + '.plist')
            legacy_loaded = loaded(legacy)
            legacy_file = (HOME / 'Library/LaunchAgents' / (legacy + '.plist')).exists()
            active = loaded(label)
            exact = path.is_file() and plist(path) == expected
            if backup and not active and not path.exists() and legacy_loaded:
                print(f'{name}: sauvegarde historique conservée (migration non effectuée)')
                continue
            print(f'{label}: bundle={exact} chargé={active} historique_actif={legacy_loaded} fichier_historique={legacy_file}')
            good &= exact and active and not legacy_loaded and not legacy_file
    return 0 if good else 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['check', 'build', 'install', 'guard-legacy'], default='check', nargs='?')
    parser.add_argument('--output', type=Path)
    parser.add_argument('--backup', action='store_true')
    parser.add_argument('--apply', action='store_true')
    parser.add_argument('--label')
    args = parser.parse_args()
    if args.apply and args.action != 'install':
        parser.error('--apply est réservé à install')
    if args.action == 'guard-legacy':
        if not args.label:
            parser.error('--label est requis')
        for backup in (False, True):
            name, _ = identity(backup)
            for idx, legacy, data in declarations(backup):
                if legacy == args.label:
                    label, *_ = bundled(backup, idx, data)
                    if loaded(label) or (HOME / 'Applications' / f'{name}.app' / 'Contents/Library/LaunchAgents' / (label + '.plist')).is_file():
                        parser.exit(1, f'{legacy}: géré par {name}; installation historique refusée\n')
        return 0
    if args.action == 'install':
        try:
            install(args.backup, args.apply)
        except (ValueError, RuntimeError, OSError, subprocess.CalledProcessError) as exc:
            parser.exit(1, f'Todoux: {exc}\n')
        return 0
    if args.action == 'check':
        return check()
    if args.output is None or not args.output.is_dir():
        parser.error('--output doit être un répertoire déjà créé')
    out = args.output.resolve()
    if out in {HOME / 'Applications', Path('/Applications')}:
        parser.error('construire dans un répertoire de staging, pas dans Applications')
    build(out, args.backup)
    return 0


if __name__ == '__main__':
    raise SystemExit(main())

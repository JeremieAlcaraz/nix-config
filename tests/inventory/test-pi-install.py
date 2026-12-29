#!/usr/bin/env python3
"""Tests hors ligne de ops/pi (infra#867) : bascule, retour arrière, comptes, drift, lanceur.

Les étapes réseau (Node, npm ci, chargement SDK) sont validées sur un conteneur isolé.
"""
import getpass
import importlib.util
import io
import json
import os
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


remote = load('pi_remote', REPO / 'ops/pi/remote.py')
manage = load('pi_manage', REPO / 'ops/pi/manage.py')


def fake_release(p, release_id):
    release = p['releases'] / release_id
    package = release / 'runtime' / remote.PI_PACKAGE
    package.mkdir(parents=True)
    (package / 'package.json').write_text(json.dumps({'bin': {'pi': 'dist/bundle/cli.js'}}))
    (release / 'base').mkdir()
    (release / 'base/build.json').write_text('{}')
    receipt = {'release_id': release_id, 'pi': '1.4.0', 'node': '22.23.4', 'agents_rev': 'a' * 40,
               'base_build_sha256': 'b', 'tree_sha256': remote.tree_digest(release)}
    (release / 'receipt.json').write_text(json.dumps(receipt))
    return release


class Remote(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.p = remote.paths(self.root)
        self.p['releases'].mkdir(parents=True)
        self.account = {'user': getpass.getuser(), 'agent_dir': '/home/consumer/.pi/agent'}
        (self.root / 'home/consumer').mkdir(parents=True)

    def tearDown(self):
        self.tmp.cleanup()

    def test_switch_keeps_previous_and_is_idempotent(self):
        fake_release(self.p, 'r1')
        fake_release(self.p, 'r2')
        self.assertTrue(remote.switch(self.p, 'r1'))
        self.assertEqual(remote.switch(self.p, 'r1'), [])
        self.assertFalse(self.p['previous'].is_symlink())
        remote.switch(self.p, 'r2')
        self.assertEqual(os.readlink(self.p['current']), 'releases/r2')
        self.assertEqual(os.readlink(self.p['previous']), 'releases/r1')

    def test_rollback_swaps_to_verified_previous(self):
        fake_release(self.p, 'r1')
        fake_release(self.p, 'r2')
        remote.switch(self.p, 'r1')
        remote.switch(self.p, 'r2')
        remote.rollback({'release_id': 'r1'}, self.p)
        self.assertEqual(os.readlink(self.p['current']), 'releases/r1')
        self.assertEqual(os.readlink(self.p['previous']), 'releases/r2')
        self.assertIn('/opt/infra/pi/current/node/bin/node', self.p['wrapper'].read_text())

    def test_rollback_refuses_modified_previous(self):
        r1 = fake_release(self.p, 'r1')
        fake_release(self.p, 'r2')
        remote.switch(self.p, 'r1')
        remote.switch(self.p, 'r2')
        (r1 / 'base/build.json').write_text('{"changed": true}')
        with self.assertRaises(remote.Refused):
            remote.rollback({'release_id': 'r1'}, self.p)
        self.assertEqual(os.readlink(self.p['current']), 'releases/r2')

    def test_tree_digest_detects_mode_and_content_drift(self):
        release = fake_release(self.p, 'r1')
        remote.verify_release(release, 'r1')
        (release / 'base/build.json').chmod(0o666)
        with self.assertRaises(remote.Refused):
            remote.verify_release(release)
        with self.assertRaises(remote.Refused):
            remote.verify_release(fake_release(self.p, 'r2'), 'r1')

    def test_account_settings_preserve_other_keys_and_converge(self):
        _, agent = remote.account_paths(self.account, self.root)
        agent.mkdir(parents=True)
        settings = agent / 'settings.json'
        settings.write_text(json.dumps({'defaultModel': 'x', 'packages': ['npm:other@1.0.0'], 'retry': {'enabled': False}}))
        settings.chmod(0o640)
        self.assertTrue(remote.configure_account(self.p, self.account, self.root))
        data = json.loads(settings.read_text())
        self.assertEqual(data['packages'], ['npm:other@1.0.0', self.p['entry']])
        self.assertEqual((data['defaultModel'], data['retry']), ('x', {'enabled': False}))
        self.assertEqual(settings.stat().st_mode & 0o777, 0o640)
        self.assertEqual(remote.configure_account(self.p, self.account, self.root), [])

    def test_account_created_private_when_absent(self):
        changes = remote.configure_account(self.p, self.account, self.root)
        _, agent = remote.account_paths(self.account, self.root)
        self.assertEqual(len(changes), 3)
        self.assertEqual(agent.stat().st_mode & 0o777, 0o700)
        self.assertEqual((agent / 'settings.json').stat().st_mode & 0o777, 0o600)
        self.assertEqual(json.loads((agent / 'settings.json').read_text()), {'packages': [self.p['entry']]})

    def test_account_refuses_invalid_settings_and_symlink(self):
        _, agent = remote.account_paths(self.account, self.root)
        agent.mkdir(parents=True)
        (agent / 'settings.json').write_text(json.dumps({'packages': 'npm:x'}))
        with self.assertRaises(remote.Refused):
            remote.configure_account(self.p, self.account, self.root)
        (agent / 'settings.json').unlink()
        (agent / 'settings.json').symlink_to(self.root / 'elsewhere.json')
        with self.assertRaises(remote.Refused):
            remote.configure_account(self.p, self.account, self.root)

    def test_foreign_wrapper_is_refused_and_own_wrapper_converges(self):
        release = fake_release(self.p, 'r1')
        self.p['wrapper'].parent.mkdir(parents=True)
        self.p['wrapper'].write_text('#!/bin/sh\nexec /usr/lib/node_modules/pi "$@"\n')
        with self.assertRaises(remote.Refused):
            remote.guard_wrapper(self.p)
        self.p['wrapper'].unlink()
        self.assertTrue(remote.ensure_wrapper(self.p, release))
        remote.guard_wrapper(self.p)
        self.assertEqual(remote.ensure_wrapper(self.p, release), [])
        self.assertEqual(self.p['wrapper'].stat().st_mode & 0o777, 0o755)

    def test_existing_staging_is_never_reused(self):
        (self.p['releases'] / '.stage-r1').mkdir()
        with self.assertRaises(remote.Refused):
            remote.stage(self.p, self.root, {'release_id': 'r1'})

    def test_rollback_requires_current_and_previous(self):
        fake_release(self.p, 'r1')
        set_link = remote.set_link
        set_link(self.p['previous'], 'releases/r1')
        with self.assertRaises(remote.Refused):
            remote.rollback({'release_id': 'r1'}, self.p)


def make_tar(entries):
    out = io.BytesIO()
    with tarfile.open(fileobj=out, mode='w') as tar:
        for name, kind, value in entries:
            info = tarfile.TarInfo(name)
            if kind == 'file':
                info.size, info.mode = len(value), 0o4755
                tar.addfile(info, io.BytesIO(value))
            else:
                info.type, info.linkname = (tarfile.SYMTYPE if kind == 'sym' else tarfile.LNKTYPE), value
                info.mode = 0o4755  # un lien dur partage l'inode : son mode s'applique à la cible
                tar.addfile(info)
    out.seek(0)
    return tarfile.open(fileobj=out)


class Extract(unittest.TestCase):
    """Le repli sans filtre tarfile (Python 3.11.2 de Debian 12) est testé quel que soit le Python local."""

    def extract(self, entries):
        saved = remote.tarfile.__dict__.pop('data_filter', None)
        self.addCleanup(lambda: saved and setattr(remote.tarfile, 'data_filter', saved))
        with tempfile.TemporaryDirectory() as tmp:
            dest = Path(tmp, 'dest')
            dest.mkdir()
            remote.safe_extract(make_tar(entries), dest)
            return sorted(p.relative_to(dest).as_posix() for p in dest.rglob('*')), (dest / 'bin/node').stat().st_mode & 0o7777 if (dest / 'bin/node').exists() else None

    def test_fallback_extracts_inner_links_and_drops_setuid(self):
        names, mode = self.extract([('bin/node', 'file', b'x'), ('bin/npm', 'sym', 'node'), ('lib/hard', 'link', 'bin/node')])
        self.assertEqual(names, ['bin', 'bin/node', 'bin/npm', 'lib', 'lib/hard'])
        self.assertEqual(mode, 0o755)

    def test_fallback_refuses_escapes(self):
        for entries in ([('../evil', 'file', b'x')], [('/abs', 'file', b'x')], [('a', 'sym', '/etc/passwd')],
                        [('a', 'sym', '../../x')], [('a', 'link', '../x')]):
            with self.assertRaises(remote.Refused, msg=entries):
                self.extract(entries)


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.base = Path(self.tmp.name)
        (self.base / 'skills/a').mkdir(parents=True)
        (self.base / 'skills/a/SKILL.md').write_text('a')
        files = {'skills/a/SKILL.md': remote.sha256(self.base / 'skills/a/SKILL.md')}
        (self.base / 'build.json').write_text(json.dumps({'files': files}))

    def tearDown(self):
        self.tmp.cleanup()

    def test_intact_base_passes(self):
        remote.verify_base(self.base)

    def test_modified_extra_or_missing_file_refused(self):
        (self.base / 'skills/a/SKILL.md').write_text('b')
        with self.assertRaises(remote.Refused):
            remote.verify_base(self.base)
        (self.base / 'skills/a/SKILL.md').write_text('a')
        (self.base / 'extra.md').write_text('x')
        with self.assertRaises(remote.Refused):
            remote.verify_base(self.base)
        (self.base / 'extra.md').unlink()
        (self.base / 'skills/a/SKILL.md').unlink()
        with self.assertRaises(remote.Refused):
            remote.verify_base(self.base)

    def test_prepared_dependencies_only_under_declared_roots(self):
        data = json.loads((self.base / 'build.json').read_text())
        (self.base / 'build.json').write_text(json.dumps(dict(data, dependencyRoots=['skills/a'])))
        (self.base / 'skills/a/node_modules/yaml').mkdir(parents=True)
        (self.base / 'skills/a/node_modules/yaml/index.js').write_text('x')
        with self.assertRaises(remote.Refused):
            remote.verify_base(self.base)
        remote.verify_base(self.base, prepared=True)
        (self.base / 'node_modules').mkdir()
        (self.base / 'node_modules/stray.js').write_text('x')
        with self.assertRaises(remote.Refused):
            remote.verify_base(self.base, prepared=True)


class Manage(unittest.TestCase):
    def test_release_id_follows_every_pin(self):
        release = manage.load_release(REPO / 'ops/pi/release.json')
        self.assertRegex(release['release_id'], r'^pi-1\.12\.0-node-22\.23\.4-agents-[0-9a-f]{12}-[0-9a-f]{8}$')
        with tempfile.NamedTemporaryFile('w', suffix='.json') as handle:
            data = json.loads((REPO / 'ops/pi/release.json').read_text())
            data['base_build_sha256'] = '0' * 64
            json.dump(data, handle)
            handle.flush()
            self.assertNotEqual(manage.load_release(Path(handle.name))['release_id'], release['release_id'])

    def test_pins_are_exact(self):
        release = json.loads((REPO / 'ops/pi/release.json').read_text())
        runtime = json.loads((REPO / 'ops/pi/runtime/package.json').read_text())
        lock = json.loads((REPO / 'ops/pi/runtime/package-lock.json').read_text())
        self.assertEqual(runtime['dependencies']['@earendil-works/pi-coding-agent'], release['pi'])
        self.assertEqual(lock['packages']['node_modules/@earendil-works/pi-coding-agent']['version'], release['pi'])
        self.assertRegex(release['agents']['rev'], r'^[0-9a-f]{40}$')
        self.assertRegex(release['pi_config']['rev'], r'^[0-9a-f]{40}$')
        self.assertRegex(release['base_build_sha256'], r'^[0-9a-f]{64}$')
        for key, entry in lock['packages'].items():
            if key:
                self.assertTrue(entry['resolved'].startswith('https://') and entry['integrity'], key)

    def test_check_bundle_carries_no_artifact(self):
        release = manage.load_release(REPO / 'ops/pi/release.json')
        data = manage.bundle(release, {'accounts': [{'user': 'pi-test'}]}, full=False)
        with tarfile.open(fileobj=io.BytesIO(data)) as tar:
            self.assertEqual(sorted(tar.getnames()), ['convergence_core.py', 'manifest.json', 'remote.py'])
            manifest = json.load(tar.extractfile('manifest.json'))
        self.assertEqual(manifest['release_id'], release['release_id'])
        self.assertEqual(manifest['accounts'], [{'user': 'pi-test', 'agent_dir': '~/.pi/agent'}])

    def test_targets_are_declared_once_with_accounts(self):
        for name, target in manage.targets().items():
            self.assertTrue(target['ssh'] and target['accounts'], name)


if __name__ == '__main__':
    sys.exit(unittest.main())

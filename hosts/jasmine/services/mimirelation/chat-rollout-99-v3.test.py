import importlib.util
import unittest
import tempfile
import json
import base64
import os
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

PATH = Path(__file__).with_name('chat-rollout-99-v3.py')
spec = importlib.util.spec_from_file_location('chat_job', PATH)
J = importlib.util.module_from_spec(spec)
spec.loader.exec_module(J)


class Tests(unittest.TestCase):
    def test_import_is_inert_and_paths_are_independent(self):
        self.assertIsNone(J.H)
        self.assertNotEqual(str(J.WORK), '/var/lib/mimirelation-actions-rollout/98-reviewed-actions')
        self.assertEqual(J.KEY, Path('/etc/mimirelation/chat-99/clover-api-key'))
        self.assertNotEqual(J.WORK, J.PREVIOUS_WORK)

    def test_wrong_helper_refuses_before_any_operation(self):
        with self.assertRaises(Exception):
            J.main({'helper': 'YWJj', 'manifest': '{}', 'phase': 'activate'})

    def test_fixed_config_preserves_actions_and_does_not_expose_key(self):
        self.assertNotIn('MIMIRELATION_ACTIONS', J.ENV_TEXT)
        self.assertNotIn('MIMIRELATION_REVIEWED_MIGRATIONS_DIR', J.ENV_TEXT)
        self.assertIn('CLOVER_API_KEY_FILE=', J.ENV_TEXT)
        self.assertNotIn('CLOVER_API_KEY=', J.ENV_TEXT)

    def test_no_migrations_apt_or_database_rollback(self):
        source = PATH.read_text()
        self.assertNotIn("'migrate', 'up'", source)
        self.assertNotIn("'apt'", source)
        self.assertNotIn('extractall', source)
        self.assertIn("'--ignore-scripts'", source)
        rollback = source[source.index('def restore_off'):source.index('def activate')]
        self.assertNotIn('before-chat.tar.gz', rollback)
        self.assertNotIn('shutil.rmtree', rollback)
        self.assertIn('node_modules-failed', rollback)

    def test_postflight_refuses_anonymous_success(self):
        def require(value, code):
            if not value:
                raise ValueError(code)
        fake = SimpleNamespace(require=require, HOST='host.tailnet.example',request=lambda *a, **k: (200, {}, b''))
        with patch.object(J, 'H', fake), self.assertRaisesRegex(ValueError, 'chat_nonpost_exposed'):
            J.checks()

    def test_snapshot_and_fingerprints_precede_enable(self):
        source = PATH.read_text()
        self.assertLess(source.index("'isolated_restore'"), source.index("'dependency_install'"))
        self.assertLess(source.index('before == protected_fingerprints()'), source.index('H.new_file(ENV, ENV_TEXT)'))
        self.assertLess(source.index("'fictional_clover_acceptance'"), source.index('H.new_file(ENV, ENV_TEXT)'))

    def test_failed_install_restores_preserved_dependencies_without_db_restore(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            repo = root / 'repo'
            repo.mkdir()
            modules = repo / 'node_modules'
            modules.mkdir()
            (modules / 'old-marker').write_text('preserved')
            work = root / 'work'
            states = {'app': 'active', 'timer': 'active', 'backup': 'inactive'}
            calls = []
            def require(value, code):
                if not value:
                    raise ValueError(code)
            def ctl(action, unit):
                calls.append((action, unit))
                states[unit] = 'inactive' if action == 'stop' else 'active'
            def run(args, label, **kwargs):
                calls.append(label)
                if label in ('snapshot', 'isolated_restore'):
                    return json.dumps({'ok': True, 'sha256': 'a' * 64})
                if label == 'dependency_install':
                    (repo / 'node_modules').mkdir()
                    raise ValueError('install_failure')
                return ''
            fake = SimpleNamespace(REPO=repo, DATA=root/'data', UNIT='app', TIMER='timer', BACKUP='backup', PB='fake-pb', NODE='fake-node', NPM='fake-npm', HOST='fictional.test',time=__import__('time'), require=require, ctl=ctl, state=lambda u:states[u], run=run, receipt=lambda d:calls.append(('receipt',d['status'])), prepare_work=lambda:work.mkdir(), no_writer=lambda:calls.append('no_writer'),capture=lambda:repo,verify_source=lambda:None,no_symlink=lambda p:None,request=lambda url, *args, **kw:(404 if url.startswith('/assistant') else 200, {}, b''))
            account = SimpleNamespace(pw_dir=str(root), pw_gid=os.getgid())
            with patch.object(J,'H',fake),patch.object(J,'WORK',work),patch.object(J,'ENV',root/'env'),patch.object(J,'DROPIN',root/'dropin'),patch.object(J,'KEY',root/'key'),patch.object(J,'preflight',return_value=account),patch.object(J,'current_actions'),patch.object(J,'protected_fingerprints',return_value={'fixture':'same'}):
                doc=J.activate(base64.b64encode(b'fictional-key-only').decode())
            self.assertEqual(doc['status'],'rolled_back_chat_off')
            self.assertTrue(doc['rollbackVerified'])
            self.assertEqual((modules/'old-marker').read_text(),'preserved')
            self.assertTrue((work/'node_modules-failed').exists())
            self.assertEqual(states,{'app':'active','timer':'active','backup':'inactive'})
            self.assertLess(calls.index('isolated_restore'),calls.index('dependency_install'))

    def fake_off(self, pair, environment='', frontend=b'VITE_MIMIRELATION_CHAT'):
        def require(value, code):
            if not value:
                raise ValueError(code)
        def request(url, *args, **kwargs):
            if url.startswith('/src/'):
                return (200, {}, frontend)
            return (pair[1] if len(args) > 1 else pair[0], {}, b'')
        fake = SimpleNamespace(UNIT='fixture',HOST='fictional.test',require=require,run=lambda *a,**k:environment,request=request)
        with patch.object(J,'H',fake),patch.object(Path,'read_text',return_value='MIMIRELATION_SECURITY=1\n'):
            return J.verify_chat_off()

    def test_legacy_and_new_off_are_distinct_accepted_profiles(self):
        self.assertTrue(self.fake_off((401,401))['legacyGateway'])
        self.assertFalse(self.fake_off((404,404))['legacyGateway'])

    def test_actually_enabled_or_unexpected_routes_refused(self):
        for pair in ((404,401),(200,200),(500,500),(401,404)):
            with self.assertRaisesRegex(ValueError,'unexpected_chat_route_profile'):
                self.fake_off(pair)

    def test_backend_frontend_enabled_flags_refused(self):
        for environment in ('MIMIRELATION_CHAT=1','OTHER=0 MIMIRELATION_CHAT=1','\"MIMIRELATION_CHAT=1\"','VITE_MIMIRELATION_CHAT=1'):
            with self.assertRaisesRegex(ValueError,'chat_flag_already_enabled'):
                self.fake_off((401,401),environment)
        with self.assertRaisesRegex(ValueError,'frontend_chat_already_enabled'):
            self.fake_off((401,401),frontend=b'{\"VITE_MIMIRELATION_CHAT\" : \"1\"}')


    def test_key_provision_exclusive_modes_and_service_readability(self):
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp) / 'chat-only'
            key = directory / 'clover-api-key'
            def new_file(p, value):
                with p.open('x') as f: f.write(value)
            fake = SimpleNamespace(new_file=new_file, run=lambda args, label: self.assertEqual((args[-2], args[-1], label), ('-r', str(key), 'chat_key_readability')))
            with patch.object(J, 'H', fake), patch.object(J, 'KEY_DIR', directory), patch.object(J, 'KEY', key), patch.object(J, 'verify_key_destination') as checked, patch.object(J.os, 'chown') as chown:
                J.provision_key('fictional-only', SimpleNamespace(pw_gid=1234))
                checked.assert_called_once()
                self.assertEqual(directory.stat().st_mode & 0o777, 0o750)
                self.assertEqual(key.stat().st_mode & 0o777, 0o640)
                self.assertEqual(chown.call_args_list[0].args, (directory, 0, 1234))
                with self.assertRaises(FileExistsError):
                    J.provision_key('must-not-overwrite', SimpleNamespace(pw_gid=1234))
                self.assertEqual(key.read_text(), 'fictional-only')

    def test_destination_and_unsafe_ancestors_refused(self):
        def require(ok, reason):
            if not ok: raise ValueError(reason)
        parent = SimpleNamespace(stat=lambda:SimpleNamespace(st_uid=0, st_mode=0o755), is_dir=lambda:True)
        directory = SimpleNamespace(exists=lambda:False, parents=[parent])
        fake = SimpleNamespace(no_symlink=lambda p:None, require=require)
        with patch.object(J,'H',fake), patch.object(J,'KEY_DIR',directory):
            J.verify_key_destination()
            directory.exists=lambda:True
            with self.assertRaisesRegex(ValueError,'exists_no_replay'): J.verify_key_destination()
            directory.exists=lambda:False
            parent.stat=lambda:SimpleNamespace(st_uid=1000, st_mode=0o755)
            with self.assertRaisesRegex(ValueError,'unsafe_chat_key_ancestor'): J.verify_key_destination()
            parent.stat=lambda:SimpleNamespace(st_uid=0, st_mode=0o777)
            with self.assertRaisesRegex(ValueError,'unsafe_chat_key_ancestor'): J.verify_key_destination()
            fake.no_symlink=lambda p:require(False,'symlink_path_refused')
            with self.assertRaisesRegex(ValueError,'symlink_path_refused'): J.verify_key_destination()

    def test_existing_credentials_untouched_and_private_key_retained_on_rollback(self):
        source = PATH.read_text()
        self.assertNotIn('/etc/mimirelation/credentials', source)
        rollback = source[source.index('def restore_off'):source.index('def activate')]
        self.assertNotIn('KEY.unlink', rollback)
        self.assertNotIn('KEY_DIR', rollback)
        self.assertLess(source.index("'isolated_restore'"), source.index('provision_key(credential, account)', source.index('def activate')))

if __name__ == '__main__':
    unittest.main()

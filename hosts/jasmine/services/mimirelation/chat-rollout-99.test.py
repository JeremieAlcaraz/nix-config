import importlib.util
import unittest
import tempfile
import json
import base64
import os
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

PATH = Path(__file__).with_name('chat-rollout-99.py')
spec = importlib.util.spec_from_file_location('chat_job', PATH)
J = importlib.util.module_from_spec(spec)
spec.loader.exec_module(J)


class Tests(unittest.TestCase):
    def test_import_is_inert_and_paths_are_independent(self):
        self.assertIsNone(J.H)
        self.assertNotEqual(str(J.WORK), '/var/lib/mimirelation-actions-rollout/98-reviewed-actions')
        self.assertEqual(J.KEY, Path('/etc/mimirelation/credentials/clover-api-key'))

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


if __name__ == '__main__':
    unittest.main()

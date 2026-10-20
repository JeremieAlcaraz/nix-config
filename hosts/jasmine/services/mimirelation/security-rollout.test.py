from contextlib import closing
import hashlib
import importlib.util
import json
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location('rollout', Path(__file__).with_name('security-rollout.py'))
m = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(m)
PAYLOAD = {'ownerLogin': 'owner@example.invalid', 'passwords': {'owner': 'A' * 40, 'relay': 'B' * 40}}

class SafetyTests(unittest.TestCase):
    def test_child_failures_never_echo_output_or_argv(self):
        child = SimpleNamespace(returncode=1, stdout='PRIVATE', stderr='PRIVATE')
        with patch.object(m.subprocess, 'run', return_value=child):
            with self.assertRaises(m.RolloutError) as error:
                m.run(['fake', 'PRIVATE'], 'migration')
        self.assertEqual(str(error.exception), 'migration_failed')

    def test_wrong_target_or_phase_refused_before_actions(self):
        manifest = '{}'
        with patch.object(m, 'CORE_MANIFEST_SHA256', hashlib.sha256(manifest.encode()).hexdigest()), patch.object(m.os, 'geteuid', return_value=0), patch.object(m.socket, 'gethostname', return_value='jasmine'), patch.object(m, 'systemctl') as operation:
            with self.assertRaisesRegex(m.RolloutError, '^invalid_phase$'):
                m.main({'phase': 'arbitrary', 'sourceManifest': manifest})
            with patch.object(m.socket, 'gethostname', return_value='not-jasmine'):
                with self.assertRaisesRegex(m.RolloutError, '^wrong_target$'):
                    m.main({'phase': 'activate', 'sourceManifest': manifest})
            with patch.object(m.os, 'geteuid', return_value=1000):
                with self.assertRaisesRegex(m.RolloutError, '^wrong_target$'):
                    m.main({'phase': 'activate', 'sourceManifest': manifest})
            operation.assert_not_called()

    def test_invalid_or_duplicate_credentials_do_not_stop_application(self):
        for passwords in ({}, {'owner': 'short', 'relay': 'B' * 40}, {'owner': 'A' * 40, 'relay': 'A' * 40}):
            with patch.object(m, 'preflight', return_value=SimpleNamespace(pw_uid=1000, pw_gid=1000)), patch.object(m, 'systemctl') as operation:
                with self.assertRaises(m.RolloutError):
                    m.activate(dict(PAYLOAD, passwords=passwords))
                operation.assert_not_called()

    def test_inflight_backup_refused_before_stopping_any_unit(self):
        with patch.object(m, 'preflight', return_value=SimpleNamespace(pw_uid=1000, pw_gid=1000)), patch.object(m, 'state', return_value='active'), patch.object(m, 'systemctl') as operation:
            with self.assertRaises(m.RolloutError):
                m.activate(PAYLOAD)
            operation.assert_not_called()

    def test_timer_race_does_not_stop_a_running_backup_or_application(self):
        calls = []
        backup = iter(['inactive', 'active'])
        def state(unit):
            return next(backup) if unit == m.BACKUP else 'active'
        with patch.object(m, 'preflight', return_value=SimpleNamespace(pw_uid=1000, pw_gid=1000)), patch.object(m, 'private_dir'), patch.object(m, 'receipt'), patch.object(m, 'state', side_effect=state), patch.object(m, 'systemctl', side_effect=lambda action, unit: calls.append((action, unit))):
            result = m.activate(PAYLOAD)
        self.assertEqual(result['status'], 'refused_before_writer_stop')
        self.assertFalse(result['applicationStopIssued'])
        self.assertEqual(calls, [('stop', m.TIMER), ('start', m.TIMER)])

    def test_snapshot_failure_holds_closed_and_never_migrates_or_restarts(self):
        calls = []
        def state(unit):
            return 'active' if unit == m.TIMER and ('stop', m.TIMER) not in calls else 'inactive'
        with patch.object(m, 'preflight', return_value=SimpleNamespace(pw_uid=1000, pw_gid=1000)), patch.object(m, 'private_dir'), patch.object(m, 'receipt'), patch.object(m, 'state', side_effect=state), patch.object(m, 'systemctl', side_effect=lambda action, unit: calls.append((action, unit))), patch.object(m, 'no_writer'), patch.object(m, 'record_fingerprints', return_value={}), patch.object(m, 'capture_reviewed_source', return_value=Path('/fictional/reviewed-source')), patch.object(m, 'run', side_effect=m.RolloutError('snapshot_failed')) as run:
            result = m.activate(PAYLOAD)
        self.assertEqual(result['status'], 'failed_held_closed')
        self.assertFalse(result['snapshotValidated'])
        self.assertNotIn(('start', m.UNIT), calls)
        self.assertNotIn(('start', m.TIMER), calls)
        self.assertEqual(run.call_count, 1)
        self.assertIn('snapshot-pocketbase.mjs', run.call_args.args[0][1])

    def test_failed_activation_preserves_original_error_and_unverified_containment(self):
        proof = {'applicationInactive': False, 'backupTimerInactive': True,
                 'writersAndListenersAbsent': False, 'verifiedClosed': False,
                 'errors': ['application_stop_failed']}
        with patch.object(m, 'preflight', return_value=SimpleNamespace(pw_uid=1000, pw_gid=1000)), patch.object(m, 'private_dir'), patch.object(m, 'receipt'), patch.object(m, 'state', return_value='inactive'), patch.object(m, 'systemctl'), patch.object(m, 'no_writer'), patch.object(m, 'record_fingerprints', return_value={}), patch.object(m, 'capture_reviewed_source', return_value=Path('/fictional/source')), patch.object(m, 'run', side_effect=m.RolloutError('snapshot_failed')), patch.object(m, 'contain_and_verify', return_value=proof):
            result = m.activate(PAYLOAD)
        self.assertEqual(result['status'], 'containment_unverified')
        self.assertEqual(result['error'], 'snapshot_failed')
        self.assertEqual(result['containment']['errors'], ['application_stop_failed'])

    def test_finish_requires_successful_receipt_and_confirmed_browser_postflight(self):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            (work / 'receipt.json').write_text(json.dumps({'status': 'failed_held_closed', 'snapshotValidated': False}))
            with patch.object(m, 'CORE_MANIFEST_SHA256', hashlib.sha256(b'{}').hexdigest()), patch.object(m, 'WORK', work), patch.object(m.os, 'geteuid', return_value=0), patch.object(m.socket, 'gethostname', return_value='jasmine'), patch('builtins.open', unittest.mock.mock_open()), patch.object(m.fcntl, 'flock'), patch.object(m, 'systemctl') as operation:
                with self.assertRaises(m.RolloutError):
                    m.main({'phase': 'finish', 'browserPostflightPassed': True, 'sourceManifest': '{}'})
                operation.assert_not_called()

    def test_bad_manifest_has_its_own_exact_negative_case(self):
        with patch.object(m, 'systemctl') as operation:
            with self.assertRaisesRegex(m.RolloutError, '^reviewed_manifest_mismatch$'):
                m.main({'phase': 'activate', 'sourceManifest': 'tampered'})
            operation.assert_not_called()

    def test_failed_stop_cannot_claim_closed_and_timer_stop_is_still_attempted(self):
        calls = []
        def stop(action, unit):
            calls.append((action, unit))
            if unit == m.UNIT:
                raise m.RolloutError('systemctl_stop_failed')
        with patch.object(m, 'systemctl', side_effect=stop), patch.object(m, 'state', side_effect=lambda unit: 'active' if unit == m.UNIT else 'inactive'), patch.object(m, 'no_writer', side_effect=m.RolloutError('application_listener_still_present')):
            proof = m.contain_and_verify()
        self.assertFalse(proof['verifiedClosed'])
        self.assertIn('application_stop_failed', proof['errors'])
        self.assertIn(('stop', m.TIMER), calls)

    def test_unknown_state_or_writer_state_cannot_claim_closed(self):
        with patch.object(m, 'systemctl'), patch.object(m, 'state', side_effect=TimeoutError('PRIVATE')), patch.object(m, 'no_writer'):
            proof = m.contain_and_verify()
        self.assertFalse(proof['verifiedClosed'])
        self.assertNotIn('PRIVATE', json.dumps(proof))
        with patch.object(m, 'systemctl'), patch.object(m, 'state', return_value='inactive'), patch.object(m, 'no_writer', side_effect=m.RolloutError('writer_not_proven_stopped')):
            self.assertFalse(m.contain_and_verify()['verifiedClosed'])

    def test_confirmed_states_and_absent_writers_prove_containment(self):
        with patch.object(m, 'systemctl'), patch.object(m, 'state', return_value='inactive'), patch.object(m, 'no_writer'):
            proof = m.contain_and_verify()
        self.assertTrue(proof['verifiedClosed'])
        self.assertEqual(proof['errors'], [])

    def test_fixed_paths_and_fail_closed_provisioning(self):
        self.assertEqual(str(m.DATA), '/var/lib/mimirelation/pb_data')
        self.assertEqual(m.EMAILS, {'owner': 'owner@mimirelation.invalid', 'relay': 'relay@mimirelation.invalid'})
        self.assertIn('existing.length !== 0', m.PROVISION)
        self.assertNotIn('superuser', m.PROVISION)
        self.assertNotIn('serve', m.PROVISION)
        self.assertIn('setPassword(password)', m.PROVISION)

    def test_offline_provisioning_actual_pb0381_no_server(self):
        # CLI migrations only: no serve, no ports, no browser installer/admin.
        repo = Path.home() / 'c/mimirelation'
        binary = repo / '.bin/pocketbase'
        self.assertTrue(binary.exists())
        with tempfile.TemporaryDirectory(prefix='mimirelation-offline-rollout-') as directory:
            root = Path(directory)
            migrations = root / 'migrations'
            migrations.mkdir()
            for file in (repo / 'pb_migrations').glob('*.js'):
                shutil.copyfile(file, migrations / file.name)
            shutil.copyfile(repo / 'security/pb_migrations/1788084700_personal_access.js', migrations / '1788084700_personal_access.js')
            credentials = root / 'credentials'
            credentials.mkdir(mode=0o700)
            for role, value in PAYLOAD['passwords'].items():
                (credentials / (role + '-password')).write_text(value)
            source = m.PROVISION.replace('/etc/mimirelation/credentials/', str(credentials) + '/')
            (migrations / '1788084710_service_accounts.js').write_text(source)
            args = [str(binary), 'migrate', 'up', '--dir=' + str(root / 'data'), '--migrationsDir=' + str(migrations), '--automigrate=false']
            result = subprocess.run(args, capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 0, 'Offline migration failed (fake data only): ' + result.stderr)
            with closing(sqlite3.connect(root / 'data/data.db')) as db:
                records = db.execute('SELECT purpose,email,active,password FROM relation_access ORDER BY purpose').fetchall()
                self.assertEqual(len(records), 2)
                for role, email, active, password in records:
                    self.assertEqual(email, m.EMAILS[role])
                    self.assertEqual(active, 1)
                    self.assertNotEqual(password, PAYLOAD['passwords'][role])
                self.assertEqual(db.execute('SELECT count(*) FROM _superusers').fetchone()[0], 0)
            # Already-recorded migration replay must not duplicate or rotate accounts.
            self.assertEqual(subprocess.run(args, capture_output=True, timeout=30).returncode, 0)
            with closing(sqlite3.connect(root / 'data/data.db')) as db:
                self.assertEqual(db.execute('SELECT count(*) FROM relation_access').fetchone()[0], 2)

if __name__ == '__main__':
    unittest.main()

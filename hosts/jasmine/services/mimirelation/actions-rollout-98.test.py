#!/usr/bin/env python3
"""Local-only fictional/mocked tests. Never dispatch SSH or host mutations."""
import importlib.util
import json
from pathlib import Path
import sqlite3
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('rollout98', Path(__file__).with_name('actions-rollout-98.py'))
g = importlib.util.module_from_spec(spec)
spec.loader.exec_module(g)

class Checks(unittest.TestCase):
    def test_import_is_inert(self):
        self.assertEqual(g.SOURCE, {})

    def test_no_writer_requires_positive_closed_socket_and_empty_lsof(self):
        with patch.object(g.subprocess, 'run', return_value=SimpleNamespace(returncode=1, stdout='', stderr='')), patch.object(g.socket, 'socket') as sock:
            sock.return_value.__enter__.return_value.connect_ex.return_value = g.errno.ECONNREFUSED
            g.no_writer()
            sock.return_value.__enter__.return_value.connect_ex.return_value = g.errno.EACCES
            with self.assertRaisesRegex(g.Refused, 'listeners_not_proven_absent'):
                g.no_writer()

    def test_lsof_warning_or_failure_is_not_no_writer_proof(self):
        for result in (SimpleNamespace(returncode=0, stdout='42', stderr=''), SimpleNamespace(returncode=1, stdout='', stderr='warning'), SimpleNamespace(returncode=127, stdout='', stderr='')):
            with self.subTest(result=result), patch.object(g.subprocess, 'run', return_value=result), self.assertRaisesRegex(g.Refused, 'writers_not_proven_absent'):
                g.no_writer()

    def test_containment_does_not_claim_closure_when_stop_or_proof_fails(self):
        with patch.object(g, 'ctl', side_effect=g.Refused('stop_failed')), patch.object(g, 'state', return_value='active'), patch.object(g, 'no_writer', side_effect=g.Refused('unknown')):
            proof = g.contain()
            self.assertFalse(proof['verifiedClosed'])
        with patch.object(g, 'ctl'), patch.object(g, 'state', return_value='inactive'), patch.object(g, 'no_writer'):
            self.assertTrue(g.contain()['verifiedClosed'])

    def test_schema_history_actual_rules_and_physical_fields_required(self):
        with tempfile.TemporaryDirectory() as td:
            data = Path(td).resolve()
            with sqlite3.connect(data / 'data.db') as db:
                db.execute('CREATE TABLE _migrations(file TEXT)')
                db.execute('CREATE TABLE _collections(name TEXT,listRule TEXT,viewRule TEXT,createRule TEXT,updateRule TEXT,deleteRule TEXT)')
                for name in ('relation_operations', 'relation_proposals'):
                    db.execute('INSERT INTO _collections VALUES(?,NULL,NULL,NULL,NULL,NULL)', (name,))
                    db.execute('CREATE TABLE ' + name + '(id TEXT,key TEXT,document TEXT)')
                    db.execute('CREATE UNIQUE INDEX idx_' + name + '_key ON ' + name + '(key)')
            with patch.object(g, 'DATA', data):
                with self.assertRaisesRegex(g.Refused, 'action_migration_not_applied'):
                    g.validate_schema()
                with sqlite3.connect(data / 'data.db') as db:
                    db.execute('INSERT INTO _migrations VALUES(?)', (g.NEW_MIGRATION,))
                g.validate_schema()
                with sqlite3.connect(data / 'data.db') as db:
                    db.execute("UPDATE _collections SET listRule='' WHERE name='relation_proposals'")
                with self.assertRaisesRegex(g.Refused, 'durable_collections_not_locked'):
                    g.validate_schema()

    def test_child_failures_never_export_output_or_argv(self):
        with patch.object(g.subprocess, 'run', return_value=SimpleNamespace(returncode=1, stdout='fictional-private-content', stderr='fictional-token')):
            with self.assertRaisesRegex(g.Refused, '^npm_failed$'):
                g.run(['fictional-secret-argv'], 'npm')

    def test_activation_pipeline_gate_order_and_failures(self):
        for fault in ('backup_race', 'bad_restore', 'migration_zero_exit_no_schema', 'fingerprint_drift', 'success'):
            with self.subTest(fault=fault), tempfile.TemporaryDirectory() as td:
                root = Path(td).resolve()
                work, stage, data = root / 'work', root / 'stage', root / 'data'
                old = root / 'old'
                old.mkdir()
                (old / g.PROVISION).write_text('fictional already-applied source')
                data.mkdir()
                states = {g.UNIT:'active', g.TIMER:'active', g.BACKUP:'active' if fault == 'backup_race' else 'inactive'}
                calls = []
                def ctl(action, unit):
                    calls.append(('ctl', action, unit))
                    states[unit] = 'active' if action == 'start' else 'inactive'
                def run(args, label, **kwargs):
                    calls.append(('run', label))
                    if label == 'snapshot':
                        return json.dumps({'ok':True,'sha256':'a'*64})
                    if label == 'isolated_restore':
                        return json.dumps({'ok':fault != 'bad_restore','sha256':'a'*64})
                    if label == 'action_source_staging':
                        (stage / 'migrations').mkdir(parents=True)
                        (stage / 'hooks').mkdir()
                    return ''
                fingerprints = iter(({'fictional':'before'}, {'fictional':'after' if fault == 'fingerprint_drift' else 'before'}))
                def schema():
                    if fault == 'migration_zero_exit_no_schema':
                        raise g.Refused('action_migration_not_applied')
                with patch.multiple(g, WORK=work, STAGE=stage, DATA=data, OLD_MIGRATIONS=old, ENV_FILE=root/'actions.env', DROPIN=root/'actions.conf'), patch.object(g, 'preflight', return_value=SimpleNamespace(pw_dir=str(root),pw_uid=0,pw_gid=0)), patch.object(g, 'prepare_work', side_effect=lambda:work.mkdir(mode=0o700)), patch.object(g, 'ctl', side_effect=ctl), patch.object(g, 'state', side_effect=lambda unit:states[unit]), patch.object(g, 'run', side_effect=run), patch.object(g, 'no_writer'), patch.object(g, 'fingerprints', side_effect=lambda:next(fingerprints)), patch.object(g, 'capture', return_value=root), patch.object(g, 'verify_source'), patch.object(g, 'chown_tree'), patch.object(g, 'verify_stage'), patch.object(g, 'validate_schema', side_effect=schema), patch.object(g, 'internal_checks', return_value={'sdkHooksRead':True}):
                    result = g.activate('owner@example.invalid')
                labels = [c[1] for c in calls if c[0] == 'run']
                if fault == 'success':
                    self.assertEqual(result['status'], 'actions_started_pending_browser')
                    self.assertEqual(states[g.UNIT], 'active')
                    self.assertEqual(states[g.TIMER], 'inactive')
                    self.assertLess(labels.index('isolated_restore'), labels.index('dependency_install'))
                    self.assertLess(labels.index('dependency_install'), labels.index('action_migration'))
                elif fault == 'backup_race':
                    self.assertEqual(result['status'], 'refused_before_writer_stop')
                    self.assertEqual(states[g.UNIT], 'active')
                    self.assertEqual(states[g.TIMER], 'active')
                    self.assertEqual(labels, [])
                else:
                    self.assertEqual(result['status'], 'failed_held_closed')
                    self.assertTrue(result['containment']['verifiedClosed'])
                    self.assertEqual(states[g.UNIT], 'inactive')
                    self.assertNotIn(('ctl','start',g.UNIT), calls)
                    self.assertFalse((root/'actions.conf').exists())
                    if fault == 'bad_restore':
                        self.assertNotIn('dependency_install', labels)
                        self.assertNotIn('action_migration', labels)

if __name__ == '__main__':
    unittest.main()

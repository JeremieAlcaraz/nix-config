#!/usr/bin/env python3
"""Fixtures offline : aucune connexion Proxmox ni modification de machine."""
import copy
import importlib.util
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from types import SimpleNamespace

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('guest_onboot', ROOT / 'ops/proxmox/guest-onboot.py')
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class Backend:
    def __init__(self, family='lxc'):
        self.data = {'digest': 'before', 'onboot': 0, 'memory': 1024,
                     'hostname' if family == 'lxc' else 'name': 'fixture',
                     'cipassword': 'synthetic-never-record'}
        self.state = {'status': 'running', 'uptime': 100}
        self.calls = []

    def config(self):
        return copy.deepcopy(self.data)

    def status(self):
        return dict(self.state)

    def set_onboot(self, value, digest):
        assert digest == self.data['digest']
        self.calls.append((value, digest))
        self.data.update(onboot=value, digest='after')


class OnbootTest(unittest.TestCase):
    def target(self, family='lxc'):
        return dict(host='fixture', node='daisy', type=family, id=140, onboot=1)

    def test_exact_flag_only_and_idempotency_both_kinds(self):
        for family in ('lxc', 'qemu'):
            backend = Backend(family)
            with tempfile.TemporaryDirectory() as temp:
                module.converge(self.target(family), backend, Path(temp), True)
                module.converge(self.target(family), backend, Path(temp), True)
                self.assertEqual(backend.calls, [(1, 'before')])
                path = next(Path(temp).glob('*.json'))
                self.assertNotIn('synthetic-never-record', path.read_text())
                self.assertEqual(os.stat(path).st_mode & 0o777, 0o600)
                self.assertEqual(json.loads(path.read_text())['phase'], 'verified')

    def test_successful_set_banner_is_not_parsed_as_json(self):
        backend = module.LiveBackend(self.target('qemu'))
        with patch.object(module.subprocess, 'run', return_value=SimpleNamespace(
                returncode=0, stdout='update VM 140: -onboot 1\n', stderr='')):
            self.assertIsNone(backend.set_onboot(1, 'before'))

    def test_check_is_read_only_even_on_drift(self):
        backend = Backend()
        with tempfile.TemporaryDirectory() as temp:
            with self.assertRaisesRegex(ValueError, 'drift'):
                module.converge(self.target(), backend, Path(temp), False)
            self.assertFalse(backend.calls)
            self.assertFalse(list(Path(temp).iterdir()))

    def test_refuses_stopped_template_lock_wrong_identity_missing_digest(self):
        for change in ({'template': 1}, {'lock': 'backup'}, {'hostname': 'other'}, {'digest': ''}):
            backend = Backend()
            backend.data.update(change)
            with self.assertRaises(ValueError):
                module.validate_before(self.target(), backend.config(), backend.status())
        backend = Backend()
        backend.state['status'] = 'stopped'
        with self.assertRaises(ValueError):
            module.validate_before(self.target(), backend.config(), backend.status())

    def test_detects_unrelated_changes_or_restart(self):
        for drift in ('memory', 'restart'):
            backend = Backend()
            original = backend.set_onboot
            def mutate(value, digest):
                original(value, digest)
                if drift == 'memory':
                    backend.data['memory'] = 999
                else:
                    backend.state['uptime'] = 0
            backend.set_onboot = mutate
            with tempfile.TemporaryDirectory() as temp:
                with self.assertRaises(ValueError):
                    module.converge(self.target(), backend, Path(temp), True)
                self.assertEqual(len(backend.calls), 1)
                self.assertEqual(json.loads(next(Path(temp).glob('*.json')).read_text())['phase'], 'attempting')

    def test_inventory_derives_target_and_requires_explicit_desire(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            path = root / 'hosts/fixture/inventory.yaml'
            path.parent.mkdir(parents=True)
            data = {'kind': 'proxmox-qemu', 'metadata': {'name': 'fixture', 'lifecycle': 'active'},
                    'spec': {'placement': {'platform': 'proxmox', 'hypervisor': 'daisy', 'vmid': 140},
                             'qemu': {'onboot': True}}}
            path.write_text(json.dumps(data))
            self.assertEqual(module.plan(root, 'fixture'), self.target('qemu'))
            del data['spec']['qemu']
            path.write_text(json.dumps(data))
            with self.assertRaisesRegex(ValueError, 'explicitly declared'):
                module.plan(root, 'fixture')
            with self.assertRaises(ValueError):
                module.plan(root, '../fixture')


if __name__ == '__main__':
    unittest.main()

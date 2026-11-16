#!/usr/bin/env python3
"""Contrat #880 : fixtures de déclaration, sans importer/lancer Pi ou Hermes."""
import copy
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / 'ops/remote-workspace/agent-contract.py'
spec = importlib.util.spec_from_file_location('agent_contract', SOURCE)
contract = importlib.util.module_from_spec(spec)
spec.loader.exec_module(contract)


def example(engine):
    return json.loads((ROOT / f'ops/remote-workspace/examples/{engine}-development.json').read_text())


def service(project='beta'):
    c = example('hermes')
    c['project'] = project
    c['workspace'] = {'root': f'/srv/{project}-dev', 'checkout': f'/srv/{project}-dev/{project}', 'adoption': 'new'}
    c['agent'].update(role='existing-service', profile='/root/.local/state/hermes-runtime',
                      service={'host': c['host'], 'unit': 'hermes-gateway.service'})
    c['backup']['runtime_contract'] = 'hosts/hyacinth/services/hermes-gateway/backup/README.md'
    return c


class ContractTests(unittest.TestCase):
    def test_two_workloads_share_no_mutable_state(self):
        a, b = contract.render_many([example('pi'), example('hermes')])
        self.assertNotEqual(a['workspace']['checkout'], b['workspace']['checkout'])
        self.assertNotEqual(a['runtime']['profile'], b['runtime']['profile'])
        self.assertTrue(set(a['runtime']['sessions']).isdisjoint(b['runtime']['sessions']))
        for value in (a, b):
            self.assertEqual(value['effects'], [])
            self.assertFalse(value['certified'])
            self.assertFalse(value['runtime']['launch_verified'])
            self.assertFalse(value['access']['permissions_verified'])
            self.assertFalse(value['access']['use_mac_ssh_agent'])
            self.assertFalse(value['backup']['restore_verified'])
        self.assertEqual(a['runtime']['environment'], {'PI_CODING_AGENT_DIR': '/srv/alpha-dev/profile'})
        self.assertEqual(b['runtime']['environment'], {'HERMES_HOME': '/srv/beta-dev/hermes-home'})

    def test_none_has_no_runtime_but_keeps_workspace_access_and_backup(self):
        c = example('pi'); c['agent'] = None
        value = contract.render(c)
        self.assertIsNone(value['runtime'])
        self.assertEqual(value['backup']['workspace_sources'], ['/srv/alpha-dev/alpha'])
        self.assertIn('git:write', value['access']['requested_operations'])

    def test_pi_uses_one_base_and_project_resources(self):
        value = contract.render(example('pi'))
        self.assertEqual(value['runtime']['resources'], {'base': '/opt/infra/pi/current/base',
                         'project': '/srv/alpha-dev/alpha/.pi', 'trust': 'explicit-before-load'})
        self.assertIn('/srv/alpha-dev/sessions', value['backup']['workspace_sources'])
        self.assertIn('/srv/alpha-dev/profile', value['backup']['workspace_sources'])

    def test_hermes_sessions_require_native_backup(self):
        value = contract.render(example('hermes'))
        self.assertIn('/srv/beta-dev/hermes-home/state.db', value['runtime']['sessions'])
        self.assertEqual(value['backup']['workspace_sources'], ['/srv/beta-dev/beta'])
        c = example('hermes'); c['backup']['runtime_contract'] = None
        self.assert_invalid(c, 'hermes-runtime-backup-required')

    def test_existing_service_is_a_shared_reference(self):
        a, b = contract.render_many([service(), service('gamma')])
        self.assertEqual(a['runtime']['session_scope'], 'shared-service')
        self.assertEqual(a['runtime']['profile'], b['runtime']['profile'])
        self.assertEqual(a['runtime']['service']['unit'], 'hermes-gateway.service')
        self.assertNotIn('argv', a['runtime'])
        self.assertEqual(a['effects'], [])

    def test_shared_service_cannot_claim_different_backup_ownership(self):
        c = service('gamma')
        c['backup']['runtime_contract'] = 'hosts/fixture-host/services/gamma/backup/README.md'
        with self.assertRaisesRegex(contract.Invalid, '^profile-collision$'):
            contract.render_many([service(), c])

    def test_same_service_cannot_claim_disjoint_homes(self):
        for different_backup in (False, True):
            a = service(); b = service('gamma')
            b['agent']['profile'] = '/var/lib/other-hermes-home'
            if different_backup:
                b['backup']['runtime_contract'] = 'hosts/fixture-host/services/gamma/backup/README.md'
            for pair in ([a, b], [b, a]):
                with self.subTest(different_backup=different_backup, first=pair[0]['project']):
                    with self.assertRaisesRegex(contract.Invalid, '^profile-collision$'):
                        contract.render_many(pair)

    def test_same_service_requires_consistent_runtime_and_backup(self):
        for field, value in [('executable', '/opt/other-hermes/bin/hermes'),
                             ('resources', '/opt/other-skills')]:
            a = service(); b = service('gamma'); b['agent'][field] = value
            with self.subTest(field=field):
                with self.assertRaisesRegex(contract.Invalid, '^profile-collision$'):
                    contract.render_many([a, b])

    def test_service_identity_is_scoped_to_host(self):
        a = service(); b = service()
        b['host'] = 'other-host'; b['agent']['service']['host'] = 'other-host'
        b['agent']['profile'] = '/var/lib/other-hermes-home'
        self.assertEqual(len(contract.render_many([a, b])), 2)

    def test_adopted_checkout_cannot_overlap_derived_pi_sessions(self):
        for checkout in ('/srv/alpha-dev/sessions', '/srv/alpha-dev/sessions/repo'):
            c = example('pi')
            c['workspace'].update(adoption='existing', checkout=checkout)
            with self.subTest(checkout=checkout):
                self.assert_invalid(c, 'sessions-overlap-checkout')
        # Le seul parent possible sous cette convention est root lui-même,
        # déjà refusé car le checkout doit être strictement sous root.
        c = example('pi')
        c['workspace'].update(adoption='existing', checkout='/srv/alpha-dev')
        self.assert_invalid(c, 'checkout-outside-root')

    def test_new_workspace_convention_and_existing_adoption(self):
        c = example('pi'); c['workspace'].update(root='/root/c/alpha', checkout='/root/c/alpha/repo')
        self.assert_invalid(c, 'workspace-convention')
        c['workspace']['adoption'] = 'existing'; c['agent']['profile'] = '/root/c/alpha/profile'
        self.assertEqual(contract.render(c)['workspace']['root'], '/root/c/alpha')

    def assert_invalid(self, value, code):
        with self.assertRaisesRegex(contract.Invalid, '^' + code + '$'):
            contract.render(value)

    def test_unknown_engine_role_and_pi_service_are_refused(self):
        for engine, role, code in [('other', 'development-cli', 'invalid-engine'),
                                   ('pi', 'daemon', 'invalid-role'),
                                   ('pi', 'existing-service', 'service-integration-undefined')]:
            c = example('pi'); c['agent'].update(engine=engine, role=role)
            self.assert_invalid(c, code)

    def test_cli_cannot_borrow_gateway_home_or_start_service(self):
        c = example('hermes'); c['agent']['profile'] = '/root/.local/state/hermes-runtime'
        self.assert_invalid(c, 'cli-profile-must-be-private')
        c = example('hermes'); c['agent']['service'] = {'host': 'fixture-host', 'unit': 'hermes-gateway.service'}
        self.assert_invalid(c, 'cli-service-forbidden')

    def test_service_identity_and_state_are_checked(self):
        for field, val, code in [('host', 'other', 'service-host-mismatch'),
                                 ('unit', 'other.service', 'unknown-service')]:
            c = service(); c['agent']['service'][field] = val; self.assert_invalid(c, code)
        c = service(); c['agent']['profile'] = '/srv/beta-dev/profile'
        self.assert_invalid(c, 'service-state-overlaps-workspace')

    def test_no_second_pi_base(self):
        c = example('pi'); c['agent']['resources'] = '/opt/infra/alpha/base'
        self.assert_invalid(c, 'single-pi-base-required')

    def test_state_code_and_credentials_must_not_overlap(self):
        cases = [('agent', 'profile', '/srv/alpha-dev/alpha/profile', 'profile-overlaps-checkout'),
                 ('agent', 'resources', '/srv/alpha-dev/base', 'resources-overlap-state'),
                 ('agent', 'executable', '/srv/alpha-dev/pi', 'executable-overlaps-state'),
                 ('access', 'ssh_key', '/srv/alpha-dev/key', 'access-overlaps-workspace')]
        for section, key, val, code in cases:
            c = example('pi'); c[section][key] = val
            with self.subTest(key=key): self.assert_invalid(c, code)
        c = service(); c['access']['api_config'] = '/root/.local/state/hermes-runtime/tea.json'
        self.assert_invalid(c, 'access-overlaps-profile')

    def test_unsafe_paths_and_shell_are_refused(self):
        for value in ['/srv/../alpha', '/srv//alpha', '/srv/alpha/', '/srv/alpha\n',
                      '/', 'relative', '/srv/alpha;id', '/srv/./alpha']:
            c = example('pi'); c['workspace']['root'] = value
            self.assert_invalid(c, 'invalid-path')

    def test_raw_secrets_commands_and_unrecognised_permissions_are_refused(self):
        for section, key in [('access', 'token'), ('agent', 'command'), ('backup', 'password')]:
            c = example('pi'); c[section][key] = 'must-never-appear'
            self.assert_invalid(c, 'invalid-fields')
        c = example('pi'); c['access']['requested_operations'] = ['admin:*']
        self.assert_invalid(c, 'invalid-operations')
        c = example('pi'); c['access']['api_config'] = c['access']['ssh_key']
        self.assert_invalid(c, 'access-path-collision')

    def test_no_silent_cross_workspace_collision(self):
        a = example('pi'); b = copy.deepcopy(a)
        with self.assertRaisesRegex(contract.Invalid, '^duplicate-workspace$'):
            contract.render_many([a, b])
        b['project'] = 'gamma'; b['workspace']['adoption'] = 'existing'
        with self.assertRaisesRegex(contract.Invalid, '^workspace-collision$'):
            contract.render_many([a, b])

    def test_nested_service_profiles_are_refused(self):
        a = service('gamma'); b = service()
        a['agent']['profile'] = b['agent']['profile'] + '/nested'
        with self.assertRaisesRegex(contract.Invalid, '^profile-collision$'):
            contract.render_many([a, b])

    def test_credentials_cannot_live_in_another_workload(self):
        a = example('pi'); b = example('hermes')
        a['access']['ssh_key'] = '/srv/beta-dev/private-key'
        with self.assertRaisesRegex(contract.Invalid, '^cross-workspace-path$'):
            contract.render_many([a, b])

    def test_access_cannot_overlap_another_service_profile(self):
        profile = '/root/.local/state/hermes-runtime'
        for field in ('ssh_key', 'api_config', 'known_hosts'):
            for value in (profile, profile + '/credential', '/root/.local/state'):
                a = example('pi'); b = service(); a['access'][field] = value
                for pair in ([a, b], [b, a]):
                    with self.subTest(field=field, value=value, first=pair[0]['project']):
                        with self.assertRaisesRegex(contract.Invalid, '^access-overlaps-other-profile$'):
                            contract.render_many(pair)

    def test_shared_known_hosts_and_service_remain_valid(self):
        a = example('pi'); b = service(); c = service('gamma')
        values = contract.render_many([a, b, c])
        self.assertEqual({v['access']['known_hosts'] for v in values}, {'/etc/ssh/ssh_known_hosts'})
        self.assertEqual(values[1]['runtime']['profile'], values[2]['runtime']['profile'])

    def test_access_paths_on_other_hosts_do_not_collide(self):
        a = example('pi'); b = service()
        a['access']['ssh_key'] = '/root/.local/state/hermes-runtime/key'
        a['host'] = 'other-host'
        self.assertEqual(len(contract.render_many([a, b])), 2)

    def test_contract_does_not_read_profiles_or_call_a_runtime(self):
        examples = [example('pi'), example('hermes')]
        with patch('subprocess.run', side_effect=AssertionError('no runtime/ssh')), \
             patch('builtins.open', side_effect=AssertionError('no profile/credential reads')):
            contract.render_many(examples)

    def test_cli_works_without_mac_env_or_ssh_agent(self):
        with tempfile.TemporaryDirectory() as tmp:
            env = {'PATH': os.defpath, 'HOME': tmp}
            # Le launcher Python macOS peut initialiser HOME/Library lui-même.
            # Mesurer ce démarrage avant les éventuels effets du validateur.
            subprocess.run([sys.executable, '-I', '-c', 'pass'], cwd=tmp, env=env,
                           check=True, capture_output=True)
            before = list(Path(tmp).rglob('*'))
            result = subprocess.run([sys.executable, '-I', str(SOURCE),
                str(ROOT / 'ops/remote-workspace/examples/pi-development.json'),
                str(ROOT / 'ops/remote-workspace/examples/hermes-development.json')],
                cwd=tmp, env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(len(json.loads(result.stdout)), 2)
            self.assertEqual(list(Path(tmp).rglob('*')), before)

    def test_invalid_cli_input_never_echoes_secret(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / 'bad.json'; p.write_text('{"token":"must-never-appear"}')
            result = subprocess.run([sys.executable, str(SOURCE), str(p)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 2)
            self.assertNotIn('must-never-appear', result.stdout + result.stderr)


if __name__ == '__main__':
    unittest.main()

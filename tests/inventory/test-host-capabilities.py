#!/usr/bin/env python3
"""Contrat capacités/agents, migration des choix et refus avant mutation."""
import importlib.util
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('host_caps', ROOT / 'ops/remote-workspace/fleet.py')
f = importlib.util.module_from_spec(spec)
spec.loader.exec_module(f)


class Contract(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        shutil.copytree(ROOT / 'schemas/remote-workspace', self.root / 'schemas/remote-workspace')
        destination = self.root / 'ops/remote-workspace'
        destination.mkdir(parents=True)
        for name in ('catalogue.json', 'shared-groups.json'):
            shutil.copy(ROOT / 'ops/remote-workspace' / name, destination / name)
        pi = self.root / 'ops/pi'
        pi.mkdir()
        (pi / 'release.json').write_text('{}')
        self.host = self.root / 'hosts/calendula'
        self.host.mkdir(parents=True)
        self.put('inventory.yaml', {'metadata': {'name': 'calendula', 'lifecycle': 'active', 'description': 'Test'},
                                   'spec': {'os': {'distribution': 'debian'}, 'workloads': [{'name': 'mimiremind'}]}})
        self.c = f.load(ROOT / 'hosts/calendula/capabilities.yaml')
        self.a = f.load(ROOT / 'hosts/calendula/agents/mimiremind-agent.yaml')
        evidence = self.root / self.a['connections'][0]['evidence'][0]
        evidence.parent.mkdir(parents=True)
        evidence.write_text('preuve documentaire, pas live')
        self.save()

    def put(self, name, value):
        p = self.host / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(json.dumps(value))

    def save(self):
        self.put('capabilities.yaml', self.c)
        self.put('agents/mimiremind-agent.yaml', self.a)

    def test_valid_contract_and_no_implicit_operations(self):
        h, a, cat, g = f.fleet(self.root)
        p = f.make_plan('calendula', h, a, cat)
        self.assertEqual(p['runtime_effects'], [])
        self.assertEqual([c['capability'] for c in p['capabilities'] if c['state'] == 'supported'], ['pi'])
        self.assertTrue(all(c['state'] == 'blocked' for c in p['capabilities'] if c['capability'] != 'pi'))

    def test_empty_declaration_is_invalid_instead_of_missing(self):
        self.put('capabilities.yaml', {})
        with self.assertRaises(f.Invalid):
            f.fleet(self.root)

    def test_schema_refuses_inline_secret_and_typo(self):
        self.c['token'] = 'synthetic-not-a-secret'
        self.save()
        with self.assertRaises(f.Invalid):
            f.fleet(self.root)

    def test_runtime_shell_not_in_contract(self):
        self.a['connections'][0]['command'] = 'echo forbidden'
        self.save()
        with self.assertRaises(f.Invalid):
            f.fleet(self.root)

    def test_workspace_dependency_is_required(self):
        self.c['requested'].remove('git')
        self.save()
        with self.assertRaisesRegex(f.Invalid, 'prérequis'):
            f.fleet(self.root)

    def test_no_permission_without_integration(self):
        self.a['connections'][0]['permissions'] = ['anything.write']
        self.save()
        with self.assertRaises(f.Invalid):
            f.fleet(self.root)

    def test_service_target_must_exist(self):
        self.a['connections'][0]['target'] = 'calendula/invented'
        self.save()
        with self.assertRaisesRegex(f.Invalid, 'workload inexistant'):
            f.fleet(self.root)

    def catalogue(self, change):
        path = self.root / 'ops/remote-workspace/catalogue.json'
        value = json.loads(path.read_text())
        change(value['capabilities'])
        path.write_text(json.dumps(value))

    def test_kind_is_required(self):
        self.catalogue(lambda c: c['git'].pop('kind'))
        with self.assertRaisesRegex(f.Invalid, 'git sans kind valide'):
            f.fleet(self.root)

    def test_unknown_kind_is_refused(self):
        self.catalogue(lambda c: c['pi'].update(kind='package'))
        with self.assertRaisesRegex(f.Invalid, 'pi sans kind valide'):
            f.fleet(self.root)

    def test_service_kind_requires_workload_on_requesting_host(self):
        self.catalogue(lambda c: (c['pi'].pop('used_by'), c['pi'].update(kind='service', workload='invented')))
        with self.assertRaisesRegex(f.Invalid, 'workload inexistant: calendula/invented'):
            f.fleet(self.root)
        self.catalogue(lambda c: c['pi'].update(workload='mimiremind'))
        f.fleet(self.root)

    def test_workload_reserved_to_service(self):
        self.catalogue(lambda c: c['git'].update(workload='mimiremind'))
        with self.assertRaisesRegex(f.Invalid, 'workload réservé'):
            f.fleet(self.root)

    def test_version_pin_must_resolve(self):
        _, _, catalogue, _ = f.fleet(self.root)
        with self.assertRaisesRegex(f.Invalid, 'pi version introuvable'):
            f.validate_references(self.root, catalogue, {})
        catalogue['capabilities']['pi']['version_pin']['file'] = 'ops/pi/missing.json'
        with self.assertRaisesRegex(f.Invalid, 'pi fichier de version absent'):
            f.validate_references(self.root, catalogue, {})

    def test_tool_and_service_require_typed_version_pin(self):
        cases = [('hermes version_pin requis', lambda c: c['hermes'].pop('version_pin')),
                 ('git version_pin requis', lambda c: c['git'].update(version_pin=c['pi']['version_pin'])),
                 ('pi version_pin attend file, path et format', lambda c: c['pi']['version_pin'].pop('format')),
                 ('pi format de version inconnu', lambda c: c['pi']['version_pin'].update(format='semver'))]
        original = (self.root / 'ops/remote-workspace/catalogue.json').read_text()
        for message, change in cases:
            with self.subTest(message):
                (self.root / 'ops/remote-workspace/catalogue.json').write_text(original)
                self.catalogue(change)
                with self.assertRaisesRegex(f.Invalid, message):
                    f.fleet(self.root)

    def test_commit_format_requires_full_sha(self):
        pin = {'file': 'ops/pi/release.json', 'path': 'pi', 'format': 'commit'}
        with self.assertRaisesRegex(f.Invalid, 'pi commit attendu'):
            f.pinned_version(ROOT, 'pi', pin)
        sha = json.loads((ROOT / 'ops/agent-tools/release.json').read_text())['gogcli']['source_commit']
        self.assertEqual(f.pinned_version(ROOT, 'gogcli', {'file': 'ops/agent-tools/release.json', 'path': 'gogcli.source_commit', 'format': 'commit'}), sha)

    def test_real_catalogue_pins_every_tool_and_service(self):
        _, _, catalogue, _ = f.fleet(ROOT)
        caps = catalogue['capabilities']
        versions = {cap: (c['version_pin']['format'], f.pinned_version(ROOT, cap, c['version_pin']))
                    for cap, c in caps.items() if c['kind'] in ('tool', 'service')}
        self.assertEqual(set(versions), {'pi', 'tuios', 'gogcli', 'beeper-cli', 'hermes', 'beeper-server'})
        hermes = json.loads((ROOT / 'hosts/hyacinth/services/hermes-gateway/release.json').read_text())['version']
        self.assertEqual(versions['hermes'], ('version', hermes))
        self.assertEqual(versions['gogcli'][0], 'commit')
        tuios = json.loads((ROOT / 'ops/tuios/release.json').read_text())['tuios']
        self.assertEqual(versions['tuios'], ('version', tuios['version']))

    def test_tuios_has_a_single_pin(self):
        # ops/tuios/release.json est la seule source : aucun consommateur ne garde
        # sa propre version, son commit ou son empreinte de binaire TUIOS.
        release = json.loads((ROOT / 'ops/tuios/release.json').read_text())
        tuios = release['tuios']
        self.assertRegex(tuios['commit'], r'^[0-9a-f]{40}$')
        linux = tuios['linux_x86_64']
        self.assertIn('/v' + tuios['version'] + '/', linux['archive_url'])
        self.assertTrue(all(re.fullmatch(r'[0-9a-f]{64}', linux[k]) for k in ('archive_sha256', 'binary_sha256')))
        consumers = ['ops/remote-workspace/terminal.py', 'hosts/primrose/services/cal-worker-dev/install-tools.sh',
                     'hosts/jasmine/services/mimirelation-dev/manage.py', 'hosts/jasmine/services/mimirelation-dev/check.py',
                     'hosts/jasmine/services/mimirelation-dev/pilot.json',
                     'hosts/aster/services/pi-dev-pilot/manage.py', 'hosts/aster/services/pi-dev-pilot/pilot.json']
        for name in consumers:
            text = (ROOT / name).read_text()
            self.assertNotRegex(text, r'tuios_(version|binary_sha256|linux_amd64_sha256)\b', name)
            self.assertNotRegex(text, r'tuios[^\n]*\b0\.1[0-9]\.[0-9]+\b|releases/download/v[0-9.]+/tuios_', name)
        for name in ['hosts/jasmine/services/mimirelation-dev/manage.py', 'hosts/aster/services/pi-dev-pilot/manage.py']:
            self.assertIn("ops/tuios/release.json", (ROOT / name).read_text(), name)
        # Le contrôleur joint le pin au bundle distant de terminal.py.
        sys.path.insert(0, str(ROOT / 'ops/remote-workspace'))
        import terminal
        self.assertEqual(terminal.TUIOS, tuios)
        self.assertIn("local['tuios-release.json'] = HERE.parent / 'tuios/release.json'", (ROOT / 'ops/remote-workspace/workspace.py').read_text())
        # Les hôtes du gestionnaire commun couvrent les consommateurs Linux.
        self.assertEqual(set(release['hosts']), {'jasmine', 'primrose', 'aster'})

    def test_real_catalogue_kinds_versions_and_consumers(self):
        hosts, _, catalogue, _ = f.fleet(ROOT)
        f.validate_references(ROOT, catalogue, hosts)
        kinds = {cap: c['kind'] for cap, c in catalogue['capabilities'].items()}
        self.assertEqual(kinds, {'remote-access': 'access', 'git': 'access', 'gitea-api': 'access',
                                 'workspace': 'workspace', 'workspace-backup': 'workspace',
                                 'pi': 'tool', 'tuios': 'tool', 'gogcli': 'tool', 'beeper-cli': 'tool',
                                 'hermes': 'tool', 'beeper-server': 'service'})
        caps = catalogue['capabilities']
        self.assertEqual(f.pinned_version(ROOT, 'pi', caps['pi']['version_pin']),
                         json.loads((ROOT / 'ops/pi/release.json').read_text())['pi'])
        self.assertEqual(caps['beeper-server']['workload'], 'beeper-server')
        self.assertIn('hyacinth/hermes-gateway', caps['hermes']['used_by'])

    def test_agent_dir_optional_and_no_local_capability_for_shared_target(self):
        shutil.rmtree(self.host / 'agents')
        self.c.update(assistance='shared', requested=[], shared_group='matrix')
        self.c.pop('pi_account')
        self.put('capabilities.yaml', self.c)
        h, a, cat, groups = f.fleet(self.root)
        self.assertFalse(a)
        self.assertEqual(f.make_plan('calendula', h, a, cat)['capabilities'], [])
        self.assertIn('✅ partagé', f.render_matrix(h, a, groups))

    def test_host_capabilities_do_not_require_an_agent(self):
        shutil.rmtree(self.host / 'agents')
        self.c.update(assistance='none', requested=['remote-access', 'git'])
        self.c.pop('pi_account')
        self.put('capabilities.yaml', self.c)
        h, a, cat, groups = f.fleet(self.root)
        self.assertFalse(a)
        self.assertEqual(len(f.make_plan('calendula', h, a, cat)['capabilities']), 2)

    def test_missing_new_host_selection_remains_unknown(self):
        shutil.rmtree(self.host / 'agents')
        (self.host / 'capabilities.yaml').unlink()
        h, a, cat, groups = f.fleet(self.root)
        self.assertIsNone(h['calendula']['capabilities'])
        self.assertEqual(f.make_plan('calendula', h, a, cat)['capabilities'], [])
        self.assertIn('| ? | ? |', f.render_matrix(h, a, groups))

    def test_duplicate_agent_identity_is_rejected(self):
        other = self.root / 'hosts/other'
        other.mkdir()
        inv = json.loads((self.host / 'inventory.yaml').read_text())
        inv['metadata']['name'] = 'other'
        (other / 'inventory.yaml').write_text(json.dumps(inv))
        (other / 'capabilities.yaml').write_text(json.dumps(self.c))
        (other / 'agents').mkdir()
        (other / 'agents/mimiremind-agent.yaml').write_text(json.dumps(self.a))
        with self.assertRaisesRegex(f.Invalid, 'dupliqué'):
            f.fleet(self.root)

    def test_credentials_cannot_be_inside_workspace(self):
        self.a['workspace'].update(root='/srv/test', checkout='/srv/test/repo', ssh_key='/srv/test/key')
        self.save()
        with self.assertRaisesRegex(f.Invalid, 'credential dans workspace'):
            f.fleet(self.root)

    def test_plan_pin_includes_source_and_declaration(self):
        h, a, cat, g = f.fleet(self.root)
        p = f.make_plan('calendula', h, a, cat)
        first = f.digest(self.root, 'calendula', p)
        (self.root / 'ops/remote-workspace/tool.py').write_text('# changed')
        self.assertNotEqual(first, f.digest(self.root, 'calendula', p))
        self.c['note'] = 'new intent'
        self.save()
        self.assertNotEqual(first, f.digest(self.root, 'calendula', p))

    def test_nixos_is_not_dispatched_to_linux_pi_installer(self):
        inv = json.loads((self.host / 'inventory.yaml').read_text())
        inv['spec']['os']['distribution'] = 'nixos'
        self.put('inventory.yaml', inv)
        with self.assertRaisesRegex(f.Invalid, 'incompatible OS'):
            f.pi_targets(self.root)

    def test_apply_refuses_before_any_mutation(self):
        h, a, cat, g = f.fleet(self.root)
        plan = f.make_plan('calendula', h, a, cat)
        pin = f.digest(self.root, 'calendula', plan)
        for extra in ([], ['--plan-sha256', pin]):
            with patch.object(f, 'ROOT', self.root), patch.object(f, 'fleet', return_value=(h, a, cat, g)), \
                 patch.object(sys, 'argv', ['fleet.py', 'apply', 'calendula', *extra]), \
                 patch.object(f.subprocess, 'run') as remote:
                self.assertEqual(f.main(), 2)
                remote.assert_not_called()

    def test_selected_supported_apply_dispatches_once(self):
        h, a, cat, g = f.fleet(self.root)
        pin = f.digest(self.root, 'calendula', f.make_plan('calendula', h, a, cat))
        with patch.object(f, 'ROOT', self.root), patch.object(f, 'fleet', return_value=(h, a, cat, g)), \
             patch.object(sys, 'argv', ['fleet.py', 'apply', 'calendula', '--capability', 'pi', '--plan-sha256', pin]), \
             patch.object(f.subprocess, 'run', return_value=subprocess.CompletedProcess([], 7)) as remote:
            self.assertEqual(f.main(), 7)
            remote.assert_called_once()
            self.assertEqual(remote.call_args.args[0][-2:], ['apply', 'calendula'])


class Migration(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.h, cls.a, cls.cat, cls.groups = f.fleet(ROOT)

    def test_interview_choices_transferred(self):
        prefs = json.loads((ROOT / 'ops/remote-workspace/archive/host-preferences.json').read_text())
        for p in prefs['hosts']:
            c = self.h[p['host']]['capabilities']
            self.assertEqual(c['note'], p['note'])
            local = [a['declaration'] for a in self.a.values() if a['host'] == p['host']]
            if p['choice'] in ('pi-tuios', 'hermes-tuios'):
                self.assertEqual(len(local), 1)
                engine = p['choice'].split('-')[0]
                self.assertIn(engine, c['requested'])
                self.assertTrue(f.BASE <= set(c['requested']))
                self.assertEqual(local[0]['channels']['telegram'], p['telegram'])
                self.assertEqual(local[0]['business_actions'] == 'requested', p['business_actions'].startswith('requested'))
            else:
                self.assertFalse(local)
                self.assertFalse((ROOT / 'hosts' / p['host'] / 'agents').exists())
                self.assertEqual(c['assistance'], p['choice'])
                if p['choice'] == 'shared':
                    self.assertEqual(self.groups[c['shared_group']]['telegram'], 'requested')
                    self.assertEqual(self.groups[c['shared_group']]['business_actions'], 'requested')

    def test_matrix_has_equal_columns_and_matches_sources(self):
        text = f.render_matrix(self.h, self.a, self.groups)
        self.assertEqual((ROOT / 'docs/reference/agents-by-host.md').read_text(), text)
        self.assertEqual({line.count('|') for line in text.splitlines() if line.startswith('|')}, {14})

    def test_public_declarations_are_not_gitignored(self):
        for path in ('hosts/calendula/capabilities.yaml', 'hosts/calendula/agents/mimiremind-agent.yaml',
                     'ops/proxmox/lxc-app-host/templates/host/capabilities.yaml'):
            result = subprocess.run(['git', 'check-ignore', '-q', '--no-index', path], cwd=ROOT)
            self.assertEqual(result.returncode, 1, path)

    def test_aster_transport_and_account_preserved(self):
        self.assertEqual(f.pi_targets(ROOT)['aster']['ssh'], ['tailscale', 'ssh', 'root@aster'])
        self.assertEqual(f.pi_targets(ROOT)['aster']['accounts'], [{'user': 'root', 'agent_dir': '~/.pi/agent'}])
        self.assertNotIn('mimosa', f.pi_targets(ROOT))
        self.assertNotIn('hyacinth', f.pi_targets(ROOT))


if __name__ == '__main__':
    unittest.main()

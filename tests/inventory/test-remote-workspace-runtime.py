#!/usr/bin/env python3
"""Régressions #862 : adoption, convergence, limites et interruption réelles du FS."""
import copy
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'ops/remote-workspace'))
import workspace as w
import convergence as cv
import backup
import terminal
import access


def projection(project='alpha', engine=None, profile=None):
    root = '/srv/' + project + '-dev'
    agent = None if engine is None else {
        'engine': engine, 'role': 'development-cli', 'executable': '/usr/local/bin/' + engine,
        'profile': profile or root + ('/profile' if engine == 'pi' else '/hermes-home'),
        'resources': '/opt/infra/pi/current/base' if engine == 'pi' else '/opt/hermes/skills', 'service': None}
    result = w.module('agent-contract').render({
        'contract_version': 1, 'host': 'lab', 'project': project,
        'workspace': {'root': root, 'checkout': root + '/' + project, 'adoption': 'existing'},
        'agent': agent, 'access': {'ssh_key': '/var/credentials/' + project + '-key',
            'known_hosts': '/var/credentials/' + project + '-hosts', 'api_config': '/var/credentials/' + project + '-api.json',
            'requested_operations': ['git:read', 'issues:read']},
        'backup': {'workspace_contract': 'hosts/lab/services/dev/backup.json',
                   'runtime_contract': 'hosts/lab/services/dev/hermes.json' if engine == 'hermes' else None}})
    result.update(service='lab/dev', origin='gitea@forge.invalid:owner/' + project + '.git', variants=[], terminal_executable='/usr/local/bin/tuios')
    result['access'].update(ssh_port=22, api_origin='https://forge.invalid')
    result['backup'].update(repository='/var/backups/' + project, password_file='/var/credentials/' + project + '-restic', state='/var/backup-state/' + project)
    return result


class Runtime(unittest.TestCase):
    def setUp(self):
        clean = patch.dict(os.environ, {'GIT_CONFIG_NOSYSTEM': '1', 'GIT_CONFIG_GLOBAL': '/dev/null'})
        clean.start(); self.addCleanup(clean.stop)
        self.tmp = tempfile.TemporaryDirectory(); self.addCleanup(self.tmp.cleanup)
        self.target = w.Target(self.tmp.name)
        self.p = projection()
        self.repo = self.prepare(self.p)

    def git(self, *args):
        return subprocess.run(['git', '-C', str(self.repo), *args], check=True, capture_output=True, text=True).stdout.strip()

    def prepare(self, p):
        for k in ('ssh_key', 'known_hosts', 'api_config'):
            f = self.target.physical(p['access'][k]); f.parent.mkdir(parents=True, exist_ok=True)
            f.write_text('fixture'); f.chmod(0o600)
        repo = self.target.physical(p['workspace']['checkout']); repo.mkdir(parents=True)
        subprocess.run(['git', 'init', '-q', str(repo)], check=True, capture_output=True)
        subprocess.run(['git', '-C', str(repo), 'remote', 'add', 'origin', p['origin']], check=True)
        (repo / 'README.md').write_text('tracked\n')
        subprocess.run(['git', '-C', str(repo), 'add', 'README.md'], check=True)
        subprocess.run(['git', '-C', str(repo), '-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '-qm', 'fixture'], check=True)
        (repo / 'untracked.txt').write_text('Keep me\n')
        return repo

    def plan(self, p=None):
        return self.target.plan(p or self.p, 'a' * 64)

    def apply(self, p=None):
        p = p or self.p
        return self.target.apply(p, 'a' * 64, self.plan(p))

    def test_read_only_plan_and_observed_schema(self):
        before = sorted(str(f) for f in Path(self.tmp.name).rglob('*'))
        plan = self.plan()
        self.assertFalse(plan['blocked'])
        self.assertEqual(before, sorted(str(f) for f in Path(self.tmp.name).rglob('*')))
        self.assertEqual('workspace', plan['capability'])
        import fleet
        filename = Path(self.tmp.name) / 'plan.json'; filename.write_text(json.dumps(plan))
        fleet.schema_check(ROOT, [filename], 'convergence-v1.schema.json')

    def test_two_convergences_preserve_git_and_uncommitted_work(self):
        head = self.git('rev-parse', 'HEAD')
        self.assertEqual('changed', self.apply()['state'])
        first = self.plan()
        self.assertEqual([], first['operations'])
        self.assertEqual('unchanged', self.target.apply(self.p, 'a' * 64, first)['state'])
        self.assertEqual(first['sha256'], self.plan()['sha256'])
        self.assertEqual(head, self.git('rev-parse', 'HEAD'))
        self.assertEqual('Keep me\n', (self.repo / 'untracked.txt').read_text())

    def test_head_change_invalidates_approved_plan(self):
        plan = self.plan()
        self.git('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '--allow-empty', '-qm', 'new head')
        with self.assertRaisesRegex(cv.Refused, 'stale-observed-plan'):
            self.target.apply(self.p, 'a' * 64, plan)

    def test_altered_launcher_is_conflict_and_never_overwritten(self):
        self.apply()
        f = self.target.physical('/srv/alpha-dev/bin/alpha'); f.write_text('# personal launcher\n')
        self.assertTrue(self.plan()['blocked'])
        with self.assertRaises(cv.Refused):
            self.target.apply(self.p, 'a' * 64, self.plan())
        self.assertEqual('# personal launcher\n', f.read_text())

    def test_new_does_not_implicitly_adopt_an_existing_checkout(self):
        self.p['workspace']['adoption'] = 'new'
        self.assertTrue(self.plan()['blocked'])

    def test_wrong_origin_is_conflict(self):
        self.git('remote', 'set-url', 'origin', 'gitea@forge.invalid:owner/foreign.git')
        self.assertTrue(self.plan()['blocked'])

    def test_unknown_credential_is_not_installable_absence(self):
        self.target.physical(self.p['access']['ssh_key']).unlink()
        plan = self.plan()
        self.assertTrue(plan['blocked'])
        self.assertEqual('unknown', next(r['state'] for r in plan['resources'] if r['id'] == 'access:ssh_key'))

    def test_credential_symlink_and_parent_symlink_refuse(self):
        f = self.target.physical(self.p['access']['ssh_key']); f.unlink(); f.symlink_to(self.repo / 'README.md')
        self.assertTrue(self.plan()['blocked'])
        root = self.target.physical('/srv/alpha-dev'); shutil.rmtree(root); root.symlink_to(self.target.physical('/var'))
        self.assertTrue(self.plan()['blocked'])

    def test_foreign_file_cannot_be_adopted(self):
        f = self.target.physical('/srv/alpha-dev/bin/alpha'); f.parent.mkdir(); f.write_text('foreign\n'); f.chmod(0o700)
        self.assertTrue(self.plan()['blocked'])

    def test_git_ssh_command_cannot_be_taken_over(self):
        self.git('config', 'core.sshCommand', 'ssh -i /foreign/key')
        self.assertTrue(self.plan()['blocked'])

    def test_declared_git_identity_is_configured_then_conform(self):
        p = {**self.p, 'git_identity': {'name': 'jeremie (lab)', 'email': 'owner@example.invalid'}}
        ops = [o['id'] for o in self.plan(p)['operations']]
        self.assertIn('identity:' + p['workspace']['checkout'], ops)
        self.apply(p)
        self.assertEqual(self.git('config', '--local', 'user.name'), 'jeremie (lab)')
        self.assertEqual(self.git('config', '--local', 'user.email'), 'owner@example.invalid')
        self.assertEqual(self.plan(p)['operations'], [])

    def test_foreign_git_identity_is_never_overwritten(self):
        self.git('config', 'user.name', 'Someone Else')
        p = {**self.p, 'git_identity': {'name': 'jeremie (lab)', 'email': 'owner@example.invalid'}}
        self.assertTrue(self.plan(p)['blocked'])
        self.assertEqual(self.git('config', '--local', 'user.name'), 'Someone Else')

    def test_undeclared_git_identity_adds_no_operation(self):
        self.assertFalse(any(o['id'].startswith('identity:') for o in self.plan()['operations']))

    def test_permission_error_means_unknown(self):
        original = self.target.check_chain
        def denied(value):
            if value == self.p['access']['known_hosts']:
                raise PermissionError('private message that must never escape')
            return original(value)
        with patch.object(self.target, 'check_chain', side_effect=denied):
            plan = self.plan()
        self.assertTrue(plan['blocked'])
        self.assertNotIn('private message', json.dumps(plan))

    def test_pi_package_composition_preserves_live_settings_and_auth(self):
        p = copy.deepcopy(self.p); pi = projection(engine='pi'); p['runtime'] = pi['runtime']; p['backup'] = pi['backup']
        profile = self.target.physical('/srv/alpha-dev/profile'); profile.mkdir()
        settings = profile / 'settings.json'; settings.write_text(json.dumps({'model': 'keep', 'packages': ['existing-package']})); settings.chmod(0o600)
        auth = profile / 'auth.json'; auth.write_text('not-read-or-changed'); auth.chmod(0o600)
        result = self.apply(p)
        self.assertEqual('changed', result['state'])
        self.assertEqual({'model': 'keep', 'packages': ['existing-package', '/opt/infra/pi/current/base']}, json.loads(settings.read_text()))
        self.assertEqual('not-read-or-changed', auth.read_text())
        self.assertEqual([], self.plan(p)['operations'])

    def test_no_agent_and_hermes_keep_distinct_state(self):
        no_agent = w.launch_body(self.p)
        self.assertNotIn('PI_CODING_AGENT_DIR', no_agent)
        self.assertIn('/bin/bash', no_agent)
        hermes = w.launch_body(projection(engine='hermes'))
        self.assertIn('HERMES_HOME=/srv/alpha-dev/hermes-home', hermes)
        self.assertNotIn('gateway', hermes)
        self.assertNotIn('--session-dir', hermes)

    def test_two_workspaces_do_not_share_sessions_profiles_or_files(self):
        second = projection('beta', engine='pi'); self.prepare(second)
        self.apply(); self.apply(second)
        self.assertEqual([], self.plan()['operations'])
        self.assertNotEqual(w.layout(self.p), w.layout(second))
        self.assertFalse(self.target.physical('/srv/alpha-dev/profile').exists())

    def test_partial_clone_is_recorded_and_never_automatically_replayed(self):
        p = projection('gamma'); p['workspace']['adoption'] = 'new'
        for k in ('ssh_key', 'known_hosts', 'api_config'):
            f = self.target.physical(p['access'][k]); f.write_text('fixture'); f.chmod(0o600)
        original = w.run
        def fail(argv, **kw):
            if 'clone' in argv:
                Path(argv[-1]).mkdir(); raise cv.Refused('injected-transport-uncertainty')
            return original(argv, **kw)
        with patch.object(w, 'run', side_effect=fail):
            result = self.apply(p)
        self.assertEqual('partial', result['state'])
        plan = self.plan(p)
        self.assertTrue(plan['requires_reconciliation'])
        self.assertTrue(plan['blocked'])

    def test_backup_filters_secrets_and_preserves_links_without_following(self):
        tree = Path(self.tmp.name) / 'source'; tree.mkdir()
        (tree / 'a').write_text('keep')
        for name in ('node_modules', 'secrets', '.ssh', 'dist'):
            (tree / name).mkdir(); (tree / name / 'hidden').write_text('excluded')
        (tree / '.env.local').write_text('excluded')
        (tree / 'link').symlink_to('/outside/private')
        entries = backup.manifest(tree)
        self.assertEqual({'a', 'link'}, set(entries))
        self.assertEqual({'link': '/outside/private'}, entries['link'])

    def test_access_output_keeps_refused_or_unreadable_proofs_unknown(self):
        with patch.object(access, 'private_file', side_effect=OSError('secret-sentinel')):
            result = access.inspect(self.p)
        self.assertEqual('unknown', result['git']['state'])
        self.assertEqual('unknown', result['api']['state'])
        self.assertNotIn('secret-sentinel', json.dumps(result))

    def test_unconfirmed_operation_is_not_counted_or_journaled_as_confirmed(self):
        with patch.object(self.target, 'atomic_write', return_value=None):
            result = self.apply()
        self.assertEqual('partial', result['state'])
        self.assertNotIn('file:/srv/alpha-dev/context.md', result['completed'])
        self.assertTrue(self.plan()['requires_reconciliation'])

    def test_private_profile_must_follow_the_existing_contract(self):
        with self.assertRaisesRegex(ValueError, 'cli-profile-must-be-private'):
            projection(engine='pi', profile='/srv/alpha-dev/private/nested/profile')

    def test_new_root_is_not_adopted_even_without_a_checkout(self):
        p = projection('fresh'); p['workspace']['adoption'] = 'new'
        self.target.physical(p['workspace']['root']).mkdir()
        rows = self.plan(p)['resources']
        self.assertEqual('new-root-already-present-without-receipt', rows[0]['observed']['reason'])

    def test_git_config_symlink_and_alternate_objects_are_refused(self):
        config = self.repo / '.git/config'
        other = Path(self.tmp.name) / 'foreign-config'; config.rename(other); config.symlink_to(other)
        self.assertTrue(self.plan()['blocked'])
        config.unlink(); other.rename(config)
        alternate = self.repo / '.git/objects/info/alternates'; alternate.write_text('/outside/objects\n')
        self.assertTrue(self.plan()['blocked'])

    def test_backup_preserves_branches_named_like_build_artifacts(self):
        self.git('branch', 'build')
        entries = backup.manifest(self.repo)
        self.assertIn('.git/refs/heads/build', entries)
        self.assertIn('.git/HEAD', entries)

    def test_backup_refuses_external_git_controls(self):
        config = self.repo / '.git/config'; other = Path(self.tmp.name) / 'external-config'
        config.rename(other); config.symlink_to(other)
        with self.assertRaisesRegex(cv.Refused, 'backup-git-symlink'):
            backup.manifest(self.repo)
        config.unlink(); other.rename(config)
        (self.repo / '.git/objects/info/alternates').write_text('/outside/objects\n')
        with self.assertRaisesRegex(cv.Refused, 'backup-git-alternates'):
            backup.manifest(self.repo)

    def test_restic_short_id_is_resolved_to_unique_full_identity(self):
        info = {'id': 'a' * 64, 'hostname': 'lab', 'tags': ['infra-workspace:alpha'], 'paths': ['/staging']}
        with patch.object(backup, 'run', return_value=json.dumps([info]).encode()) as invoke:
            result = backup.snapshot_info(self.p, 'a' * 8, env={})
        self.assertEqual('a' * 64, result['id'])
        self.assertEqual(['restic', '--no-cache', 'snapshots', '--json', 'a' * 8], invoke.call_args.args[0])
        with patch.object(backup, 'run', return_value=json.dumps([info, info]).encode()):
            with self.assertRaisesRegex(cv.Refused, 'snapshot-prefix-ambiguous'):
                backup.snapshot_info(self.p, 'a' * 8, env={})
        info['hostname'] = 'foreign'
        with patch.object(backup, 'run', return_value=json.dumps([info]).encode()):
            with self.assertRaisesRegex(cv.Refused, 'snapshot-identity-mismatch'):
                backup.snapshot_info(self.p, 'a' * 8, env={})

    def test_terminal_uses_declared_executable(self):
        self.p['terminal_executable'] = '/opt/tuios/bin/tuios'
        value = terminal.access_plan(self.p)
        self.assertEqual('/opt/tuios/bin/tuios', value['mac_argv'][-3])
        self.assertIn('RemoteCommand /opt/tuios/bin/tuios attach alpha', value['ssh_alias'])

    def test_integration_helpers_default_to_dry_run(self):
        for name in ('integration-remote-workspace.py', 'integration-remote-workspace-transport.py'):
            argv = [sys.executable, str(ROOT / 'tests/inventory' / name)]
            if name == 'integration-remote-workspace.py': argv.append('verify')
            result = subprocess.run(argv, check=True, capture_output=True, text=True)
            self.assertTrue(json.loads(result.stdout)['dry_run'])

    def test_terminal_access_has_no_mac_agent_or_implicit_create(self):
        value = terminal.access_plan(self.p)
        self.assertFalse(value['created'])
        self.assertIn('ForwardAgent no', value['ssh_alias'])
        self.assertEqual('attach', value['mac_argv'][-2])
        with self.assertRaises(cv.Refused):
            terminal.access_plan(self.p, 'foreign')


class Declarations(unittest.TestCase):
    def setUp(self):
        import fleet
        self.fleet = fleet
        self.tmp = tempfile.TemporaryDirectory(); self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        shutil.copytree(ROOT / 'schemas/remote-workspace', self.root / 'schemas/remote-workspace')
        ops = self.root / 'ops/remote-workspace'; ops.mkdir(parents=True)
        for n in ('catalogue.json', 'shared-groups.json'):
            shutil.copy(ROOT / 'ops/remote-workspace' / n, ops / n)
        self.host = self.root / 'hosts/ws862-lab'; self.host.mkdir(parents=True)
        (self.host / 'inventory.yaml').write_text(json.dumps({'metadata': {'name': 'ws862-lab', 'lifecycle': 'active', 'description': 'Fixture'}, 'spec': {'os': {'distribution': 'debian'}, 'workloads': [{'name': 'dev'}]}}))
        self.caps = fleet.load(ROOT / 'ops/remote-workspace/examples/workspaces.yaml')
        self.agent = fleet.load(ROOT / 'ops/remote-workspace/examples/beta-agent.yaml')
        contracts = self.host / 'services/dev'; contracts.mkdir(parents=True)
        (contracts / 'backup.json').write_text('{}')
        self.save()

    def save(self):
        (self.host / 'capabilities.yaml').write_text(json.dumps(self.caps))
        agents = self.host / 'agents'; agents.mkdir(exist_ok=True)
        (agents / 'beta-agent.yaml').write_text(json.dumps(self.agent))

    def test_two_yaml_workloads_one_agent_and_one_without_agent(self):
        hosts, agents, _, _ = self.fleet.fleet(self.root)
        values = w.declarations('ws862-lab', hosts, agents)
        self.assertIsNone(values[0]['runtime'])
        self.assertEqual('pi', values[1]['runtime']['engine'])
        self.assertEqual('beta', values[1]['project'])
        self.assertEqual('/srv/beta-dev/profile', values[1]['runtime']['profile'])

    def test_git_identity_is_optional_literal_and_validated(self):
        hosts, agents, _, _ = self.fleet.fleet(self.root)
        self.assertIsNone(w.declarations('ws862-lab', hosts, agents)[1]['git_identity'])
        self.caps['workspaces'][0]['git_identity'] = {'name': 'jeremie (ws862-lab)', 'email': 'owner@example.invalid'}; self.save()
        hosts, agents, _, _ = self.fleet.fleet(self.root)
        self.assertEqual('jeremie (ws862-lab)', w.declarations('ws862-lab', hosts, agents)[0]['git_identity']['name'])
        self.caps['workspaces'][0]['git_identity'] = {'name': 'x\n[core]', 'email': 'owner@example.invalid'}; self.save()
        with self.assertRaises(self.fleet.Invalid): self.fleet.fleet(self.root)

    def test_duplicate_projects_refused(self):
        self.caps['workspaces'].append(copy.deepcopy(self.caps['workspaces'][0])); self.save()
        with self.assertRaises(self.fleet.Invalid): self.fleet.fleet(self.root)

    def test_agent_reference_must_point_back_to_same_workspace(self):
        self.agent['workspace_ref'] = 'alpha'; self.save()
        with self.assertRaises(self.fleet.Invalid): self.fleet.fleet(self.root)

    def test_legacy_and_reference_cannot_coexist(self):
        self.agent['workspace'] = {}; self.save()
        with self.assertRaises(self.fleet.Invalid): self.fleet.fleet(self.root)

    def test_adopted_checkout_cannot_overlap_variant_sessions(self):
        self.caps['workspaces'][0].update(adoption='existing', checkout='/srv/alpha-dev/sessions'); self.save()
        with self.assertRaises(self.fleet.Invalid): self.fleet.fleet(self.root)

    def test_pi_uses_only_the_canonical_shared_base(self):
        self.agent['development'] = {'resources': '/opt/other-base'}; self.save()
        with self.assertRaises(self.fleet.Invalid): self.fleet.fleet(self.root)

    def test_backup_state_and_credentials_stay_outside_every_workspace(self):
        self.caps['workspaces'][0]['backup']['state'] = '/srv/beta-dev/backup'; self.save()
        with self.assertRaises(self.fleet.Invalid): self.fleet.fleet(self.root)

    def test_foreign_service_and_missing_backup_contract_are_refused(self):
        self.caps['workspaces'][0]['service'] = 'ws862-lab/missing'; self.save()
        with self.assertRaises(self.fleet.Invalid): self.fleet.fleet(self.root)
        self.caps['workspaces'][0]['service'] = 'ws862-lab/dev'
        self.caps['workspaces'][0]['backup']['workspace_contract'] = 'hosts/ws862-lab/missing.json'; self.save()
        with self.assertRaises(self.fleet.Invalid): self.fleet.fleet(self.root)


if __name__ == '__main__':
    unittest.main()

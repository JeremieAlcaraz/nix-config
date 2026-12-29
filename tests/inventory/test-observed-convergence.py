#!/usr/bin/env python3
"""Fixtures sans réseau : moteur, installateur réutilisé, processus contrôleur/cible.

Node/npm/SDK sont substitués ; fichiers, verrous, journaux et flux sont réels.
Aucune preuve de certification d'un host ou d'un vrai SDK n'est déduite de ces tests.
"""
import contextlib
import getpass
import hashlib
import importlib.util
import io
import json
import multiprocessing
import os
from pathlib import Path
import shlex
import socket
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


core = load('infra_convergence', ROOT / 'ops/remote-workspace/convergence.py')
pi = load('infra_pi_remote', ROOT / 'ops/pi/remote.py')
module = load('infra_pi_convergence', ROOT / 'ops/pi/convergence.py')
manage = load('convergence_manage', ROOT / 'ops/pi/manage.py')
fleet = load('convergence_fleet', ROOT / 'ops/remote-workspace/fleet.py')
BASE = json.dumps({'files': {}})


def installed(p, manifest):
    path = p['releases'] / manifest['release_id']
    package = path / 'runtime' / pi.PI_PACKAGE
    package.mkdir(parents=True)
    (package / 'package.json').write_text(json.dumps({'bin': {'pi': 'dist/bundle/cli.js'}}))
    (path / 'base').mkdir()
    (path / 'base/build.json').write_text(BASE)
    receipt = {k: manifest[k] for k in ('release_id', 'pi', 'agents_rev', 'base_build_sha256')}
    receipt.update(node=manifest['node']['version'], tree_sha256=pi.tree_digest(path))
    (path / 'receipt.json').write_text(json.dumps(receipt))
    return path


def snapshot(root):
    return {str(p.relative_to(root)): (p.lstat().st_mode, p.lstat().st_uid, p.lstat().st_gid,
                                      p.lstat().st_mtime_ns, os.readlink(p) if p.is_symlink() else (None if p.is_dir() else p.read_bytes()))
            for p in root.rglob('*') if '.lock' != p.name and 'host-capabilities' not in p.parts}


def lock_child(p, connection):
    with pi.locked(p):
        connection.send('locked')
        connection.recv()


class Fixture(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        (self.root / 'etc').mkdir()
        (self.root / 'etc/os-release').write_text('ID=debian\n')
        platform = patch.multiple(pi.platform, system=lambda: 'Linux', machine=lambda: 'aarch64')
        platform.start()
        self.addCleanup(platform.stop)
        self.p = pi.paths(self.root)
        self.host = socket.gethostname().split('.')[0]
        self.target = {'ssh': ['fixture'], 'accounts': [{'user': getpass.getuser(), 'agent_dir': '/home/consumer/.pi/agent'}], 'source': 'fixture'}
        (self.root / 'home/consumer').mkdir(parents=True)
        self.release = manage.load_release(ROOT / 'ops/pi/release.json')
        self.release.update(release_id='fixture-r1', base_build_sha256=hashlib.sha256(BASE.encode()).hexdigest())
        self.manifest = manage.manifest_for(self.release, self.target)
        self.smoke = patch.object(pi, 'smoke', return_value=[])
        self.smoke.start()
        self.addCleanup(self.smoke.stop)

    def plan(self):
        return module.observed_plan(self.host, self.manifest, self.p, 'a' * 64)

    def apply(self, value):
        with pi.locked(self.p):
            return module.apply_operations(value, self.manifest, self.p, self.root)

    def stage(self, p, bundle, manifest):
        return installed(p, manifest)

    def initial(self):
        with patch.object(pi, 'stage', side_effect=self.stage):
            value = self.apply(self.plan())
        self.assertEqual(value['state'], 'changed')
        self.assertEqual(value['changed'], 4)
        return value

class Convergence(Fixture):
    def test_initial_and_second_apply_preserve_bytes_modes_and_mtimes(self):
        self.initial()
        before = snapshot(self.root)
        journal = core.Journal(self.p['state']).path.read_bytes()
        with patch.object(pi, 'stage', side_effect=AssertionError('no installation')):
            value = self.apply(self.plan())
        self.assertEqual((value['state'], value['changed']), ('unchanged', 0))
        self.assertEqual(snapshot(self.root), before)
        self.assertEqual(core.Journal(self.p['state']).path.read_bytes(), journal)
        self.assertEqual(value['active_processes'], 'unverified')

    def test_single_settings_change_preserves_other_keys(self):
        self.initial()
        _, agent = pi.account_paths(self.target['accounts'][0], self.root)
        settings = agent / 'settings.json'
        settings.write_text(json.dumps({'packages': [], 'defaultModel': 'keep', 'private': 'synthetic-secret'}))
        before = snapshot(self.root)
        value = self.apply(self.plan())
        self.assertEqual(value['changed'], 1)
        self.assertEqual(json.loads(settings.read_text())['defaultModel'], 'keep')
        self.assertEqual(json.loads(settings.read_text())['private'], 'synthetic-secret')
        changed = [p for p, data in snapshot(self.root).items() if before.get(p) != data]
        self.assertEqual(set(changed), {str(settings.relative_to(self.root)), str(agent.relative_to(self.root))})
        self.assertNotIn('synthetic-secret', json.dumps(self.plan()))
        self.assertNotIn('synthetic-secret', core.Journal(self.p['state']).path.read_text())

    def test_altered_release_is_blocked_despite_receipt(self):
        self.initial()
        (self.p['releases'] / self.manifest['release_id'] / 'base/build.json').write_text('changed')
        value = self.plan()
        self.assertTrue(value['blocked'])
        with self.assertRaises(core.Refused):
            self.apply(value)

    def test_foreign_wrapper_blocks_before_release_install(self):
        self.p['wrapper'].parent.mkdir(parents=True)
        self.p['wrapper'].write_text('foreign')
        value = self.plan()
        self.assertTrue(value['blocked'])
        self.assertFalse(self.p['releases'].exists())

    def test_mode_drift_is_the_only_change(self):
        self.initial()
        self.p['wrapper'].chmod(0o700)
        self.assertEqual(self.apply(self.plan())['changed'], 1)
        self.assertEqual(self.p['wrapper'].stat().st_mode & 0o777, 0o755)

    def test_unsupported_architecture_is_a_prerequisite_conflict(self):
        with patch.object(pi.platform, 'machine', return_value='unsupported'):
            value = self.plan()
        self.assertTrue(value['blocked'])
        self.assertEqual(value['resources'][0]['state'], 'conflict')
        self.assertFalse(self.p['releases'].exists())

    def test_readonly_plan_never_creates_lock_or_journal(self):
        self.plan()
        self.assertFalse(self.p['home'].exists())
        self.assertFalse(self.p['state'].exists())

    def test_observation_permission_failure_is_unknown_and_cannot_install(self):
        self.initial()
        before = snapshot(self.root)
        with patch.object(pi, 'verify_release', side_effect=PermissionError()):
            value = self.plan()
        self.assertEqual(next(r for r in value['resources'] if r['id'].endswith('/release'))['state'], 'unknown')
        self.assertTrue(value['blocked'])
        self.assertEqual(snapshot(self.root), before)

    def test_timeout_is_unknown_and_exception_payload_is_not_exposed(self):
        self.initial()
        with patch.object(pi, 'smoke', side_effect=TimeoutError('synthetic-secret')):
            value = self.plan()
        self.assertEqual(next(r for r in value['resources'] if r['id'].endswith('/release'))['state'], 'unknown')
        self.assertTrue(value['blocked'])
        self.assertNotIn('synthetic-secret', json.dumps(value))
        with patch.object(pi.subprocess, 'run', side_effect=subprocess.TimeoutExpired('private-command', 1, output='private-output')):
            with self.assertRaises(TimeoutError) as failure:
                pi.run(['fixed-command'])
        self.assertNotIn('private', str(failure.exception))

    def test_special_release_file_is_refused_without_opening_it(self):
        self.initial()
        os.mkfifo(self.p['releases'] / self.manifest['release_id'] / 'fifo')
        self.assertTrue(self.plan()['blocked'])

    def test_interruption_before_write_also_requires_reconciliation(self):
        with patch.object(pi, 'stage', side_effect=OSError('before effect')):
            value = self.apply(self.plan())
        self.assertEqual((value['state'], value['changed']), ('unknown', 0))
        self.assertFalse(self.p['releases'].exists())
        self.assertTrue(self.plan()['requires_reconciliation'])
        with self.assertRaises(pi.Refused):
            pi.apply(self.root, self.manifest, self.p)

    def test_system_account_missing_is_unknown_not_absent(self):
        with patch.object(pi.pwd, 'getpwnam', side_effect=KeyError()):
            value = self.plan()
        self.assertEqual(value['resources'][-1]['state'], 'unknown')
        self.assertTrue(value['blocked'])

    def test_settings_symlink_is_a_conflict(self):
        _, agent = pi.account_paths(self.target['accounts'][0], self.root)
        agent.mkdir(parents=True)
        (agent / 'settings.json').symlink_to(self.root / 'credentials-never-read')
        self.assertEqual(self.plan()['resources'][-1]['state'], 'conflict')

    def test_unreadable_profile_is_not_reported_configured(self):
        self.initial()
        _, agent = pi.account_paths(self.target['accounts'][0], self.root)
        (agent / 'settings.json').chmod(0o000)
        self.assertEqual(self.plan()['resources'][-1]['state'], 'conflict')

    def test_existing_conform_install_is_adopted_without_reinstall(self):
        path = installed(self.p, self.manifest)
        pi.switch(self.p, self.manifest['release_id'])
        pi.ensure_wrapper(self.p, path)
        pi.configure_account(self.p, self.target['accounts'][0], self.root)
        # L'adoption ajoute ses verrous techniques une fois ; mesurer les ressources
        # après cette préparation, comme pour une installation gérée déjà verrouillable.
        with pi.locked(self.p):
            before = snapshot(self.root)
            self.assertEqual(module.apply_operations(self.plan(), self.manifest, self.p)['changed'], 0)
            self.assertEqual(before, snapshot(self.root))

    def test_version_change_keeps_verified_previous(self):
        self.initial()
        self.manifest['release_id'] = 'fixture-r2'
        with patch.object(pi, 'stage', side_effect=self.stage):
            value = self.apply(self.plan())
        self.assertEqual(value['changed'], 2)  # release et current, pas le lanceur ou les settings
        self.assertEqual(os.readlink(self.p['previous']), 'releases/fixture-r1')

    def test_version_change_does_not_probe_a_release_not_installed_yet(self):
        self.initial()
        self.manifest['release_id'] = 'fixture-r2'
        probed = []

        def smoke(p, release, manifest, user=None):
            probed.append((release.name, user))
            if not release.is_dir():
                raise FileNotFoundError(release)  # comportement réel de remote.smoke
            return []
        with patch.object(pi, 'smoke', side_effect=smoke):
            plan = self.plan()
            self.assertFalse(plan['blocked'])
            self.assertEqual(probed, [])
            with patch.object(pi, 'stage', side_effect=self.stage):
                self.assertEqual(self.apply(plan)['state'], 'changed')
        self.assertIn(('fixture-r2', getpass.getuser()), probed)  # compte vérifié après l'installation

    def test_escape_current_and_partial_staging_block(self):
        self.p['home'].mkdir(parents=True)
        self.p['current'].symlink_to('/outside')
        self.assertTrue(self.plan()['blocked'])
        self.p['current'].unlink()
        (self.p['releases'] / '.stage-fixture-r1').mkdir(parents=True)
        self.assertTrue(self.plan()['blocked'])

    def test_failed_operation_records_uncertainty_and_blocks_legacy_apply(self):
        def interrupted(p, bundle, manifest):
            installed(p, manifest)
            raise OSError('synthetic secret must never be logged')
        with patch.object(pi, 'stage', side_effect=interrupted):
            value = self.apply(self.plan())
        self.assertEqual(value['state'], 'unknown')
        self.assertEqual(core.Journal(self.p['state']).head()['event'], 'started')
        with self.assertRaises(pi.Refused):
            pi.apply(self.root, self.manifest, self.p)
        fresh = self.plan()
        self.assertTrue(fresh['requires_reconciliation'])
        self.assertFalse(fresh['blocked'])  # état réellement vérifié, nouvelle approbation possible
        self.assertNotIn('synthetic secret', json.dumps(value))
        self.assertEqual(self.apply(fresh)['state'], 'changed')

    def test_concurrent_legacy_writer_cannot_enter(self):
        ctx = multiprocessing.get_context('fork')
        parent, child = ctx.Pipe()
        process = ctx.Process(target=lock_child, args=(self.p, child))
        process.start()
        try:
            self.assertTrue(parent.poll(5))
            self.assertEqual(parent.recv(), 'locked')
            with self.assertRaises(pi.Refused):
                pi.rollback(self.manifest, self.p)
        finally:
            parent.send('release')
            process.join(5)
            if process.is_alive():
                process.kill()
            parent.close()
            child.close()

    def test_protocol_rejects_cycles_duplicate_ids_and_changed_plan(self):
        resource = {'id': 'x', 'state': 'conform', 'observed': {}, 'action': 'configure', 'effects': [], 'requires': ['x']}
        with self.assertRaises(core.Refused):
            core.plan('host', {}, [resource], 'a' * 64)
        resource['requires'] = []
        with self.assertRaises(core.Refused):
            core.plan('host', {}, [resource, resource], 'a' * 64)
        value = self.plan()
        value['operations'] = []
        with self.assertRaises(core.Refused):
            core.valid_plan(value)

    def test_incompatible_cli_flags_refuse_before_any_remote_dispatch(self):
        for entry, argv in [(manage, ['pi', 'apply', 'fixture', '--observed']),
                            (manage, ['pi', 'plan', '--plan-file', '/unused']),
                            (fleet, ['capabilities', 'apply', 'fixture', '--observed'])]:
            with self.subTest(argv=argv), patch.object(sys, 'argv', argv), contextlib.redirect_stderr(io.StringIO()):
                with self.assertRaises(SystemExit) as failure:
                    entry.main()
                self.assertEqual(failure.exception.code, 2)

    def test_schema_and_journal_are_bounded(self):
        value = self.plan()
        with tempfile.TemporaryDirectory() as tmp:
            paths = []
            for n, document in enumerate([value, core.result(value, 'unknown')]):
                p = Path(tmp) / f'{n}.json'
                p.write_text(json.dumps(document))
                paths.append(p)
            fleet.schema_check(ROOT, paths, 'convergence-v1.schema.json')
            value['unexpected'] = True
            paths[0].write_text(json.dumps(value))
            with self.assertRaises(fleet.Invalid):
                fleet.schema_check(ROOT, paths[:1], 'convergence-v1.schema.json')
        journal = core.Journal(self.p['state'])
        for _ in range(140):
            journal.record('a' * 32, 'finished', 'b' * 64)
        self.assertEqual(len(journal.read()), 128)
        self.assertEqual(journal.path.stat().st_mode & 0o777, 0o600)

    def test_live_profile_rewrite_does_not_stale_the_plan(self):
        self.initial()
        before = self.plan()
        _, agent = pi.account_paths(self.target['accounts'][0], self.root)
        settings = agent / 'settings.json'
        data = json.loads(settings.read_text())
        data['lastChangelogVersion'] = 'fixture'
        # Réécriture atomique comme Pi : inode, taille et mtime changent, pas la propriété.
        (agent / 'settings.tmp').write_text(json.dumps(data))
        os.chmod(agent / 'settings.tmp', settings.stat().st_mode & 0o7777)
        os.replace(agent / 'settings.tmp', settings)
        (agent / 'sessions').mkdir()
        self.assertEqual(before['sha256'], self.plan()['sha256'])
        data['packages'] = []
        settings.write_text(json.dumps(data))
        self.assertNotEqual(before['sha256'], self.plan()['sha256'])

    def test_corrupt_journal_is_a_named_refusal(self):
        self.p['state'].mkdir(parents=True)
        (self.p['state'] / 'events.jsonl').write_text('{not json\n')
        with self.assertRaises(core.Refused) as failure:
            self.plan()
        self.assertEqual(str(failure.exception), 'invalid-journal')

    def test_schema_generator_matches_committed_schema(self):
        subprocess.run([sys.executable, str(ROOT / 'scripts/inventory/generate-convergence-schema.py'), '--check'],
                       check=True, capture_output=True)

    def test_control_program_keeps_argument_margin(self):
        # Transmis en un seul argument SSH ; Linux limite un argument à 128 KiB.
        self.assertLess(len(manage.control_program().encode()), 96 * 1024)

    def test_source_digest_ignores_other_hosts_and_docs_but_pins_own_declaration(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(manage, 'REPO', Path(tmp)), patch.object(manage, 'HERE', Path(tmp) / 'ops/pi'), patch.object(manage, 'manifest_for', return_value=self.manifest):
            root = Path(tmp)
            own = root / 'hosts' / self.host / 'capabilities.yaml'
            own.parent.mkdir(parents=True)
            own.write_text('intent: one')
            # protocol() est le module réel, pas une copie absente dans la fixture de hash.
            with patch.object(manage, 'protocol', return_value=core):
                before = manage.source_fingerprint(self.host, self.target, self.release)
                (root / 'docs').mkdir()
                (root / 'docs/note.md').write_text('unrelated')
                other = root / 'hosts/other'
                other.mkdir()
                (other / 'capabilities.yaml').write_text('unrelated')
                self.assertEqual(before, manage.source_fingerprint(self.host, self.target, self.release))
                own.write_text('intent: two')
                self.assertNotEqual(before, manage.source_fingerprint(self.host, self.target, self.release))


class Wire(Fixture):
    """Contrôleur et cible dans deux processus : sockets/SSH remplacés par un pipe local."""
    def setUp(self):
        super().setUp()
        program = manage.control_program()
        end = 'raise SystemExit(sys.modules["infra_pi_convergence"].main())\n'
        fixture = (f'from pathlib import Path\np=sys.modules["infra_pi_remote"]\nold_paths=p.paths\np.paths=lambda:old_paths(Path({str(self.root)!r}))\np.smoke=lambda *a,**k:[]\np.platform.system=lambda:"Linux"\np.platform.machine=lambda:"aarch64"\n'
                   'm=sys.modules["infra_pi_convergence"]\nm.os.geteuid=lambda:0\n')
        # exec(sys.argv[1]) reçoit une commande shell ; notre transport de fixture la déquote.
        self.target['ssh'] = [sys.executable, '-c', 'import shlex,sys;exec(shlex.split(sys.argv[1])[-1])']
        self.program = program.replace(end, fixture + end)

    def call(self, phase, expected=None, program=None):
        with patch.object(manage, 'control_program', return_value=program or self.program):
            return manage.converge(self.host, self.target, self.release, phase, expected)

    def test_controller_initial_install_builds_once_then_reuses_actual_state(self):
        import inspect
        cache = self.root / 'controller-cache'
        (cache / 'base').mkdir(parents=True)
        (cache / 'base/build.json').write_text(BASE)
        (cache / 'build.py').write_text('pass\n')
        end = 'raise SystemExit(sys.modules["infra_pi_convergence"].main())\n'
        fixture = 'import json\npi=p\nBASE=' + repr(BASE) + '\n' + inspect.getsource(installed)
        fixture += '\np.stage=lambda p,b,m:installed(p,m)\n'
        program = self.program.replace(end, fixture + end)
        before = self.call('plan', program=program)
        original = manage.bundle

        def outside_target_locks(*args):
            with pi.locked(self.p):  # échouerait si la cible détenait déjà ses verrous
                pass
            return original(*args)
        with patch.object(manage, 'build', return_value=cache) as build, patch.object(manage, 'bundle', side_effect=outside_target_locks):
            result = self.call('apply', before, program)
            self.assertEqual(result['changed'], 4)
            self.assertEqual(build.call_count, 1)
        after = self.call('plan', program=program)
        state = snapshot(self.root)
        with patch.object(manage, 'build', side_effect=AssertionError('no build')), patch.object(manage, 'bundle', side_effect=AssertionError('no bundle/transfer')):
            result = self.call('apply', after, program)
        self.assertEqual((result['state'], result['changed']), ('unchanged', 0))
        self.assertEqual(state, snapshot(self.root))

    def test_controller_noop_does_not_build_or_transfer_artifact(self):
        self.initial()
        before = snapshot(self.root)
        value = self.call('plan')
        with patch.object(manage, 'bundle', side_effect=AssertionError('must not build or transfer')):
            result = self.call('apply', value)
        self.assertEqual((result['state'], result['changed']), ('unchanged', 0))
        self.assertEqual(snapshot(self.root), before)

    def test_stale_observed_plan_and_source_change_refuse_before_build(self):
        self.initial()
        value = self.call('plan')
        self.p['wrapper'].chmod(0o700)
        with patch.object(manage, 'bundle', side_effect=AssertionError('no artifact')):
            with self.assertRaises(manage.ConvergenceError):
                self.call('apply', value)
        self.assertEqual(self.p['wrapper'].stat().st_mode & 0o777, 0o700)
        value['source_sha256'] = 'b' * 64
        value['sha256'] = core.digest({k: v for k, v in value.items() if k != 'sha256'})
        with self.assertRaises(ValueError):
            self.call('apply', value)

    def test_unconfirmed_journal_requires_an_explicit_new_plan(self):
        self.initial()
        before = snapshot(self.root)
        core.Journal(self.p['state']).record('c' * 32, 'started', 'd' * 64, self.host + '/pi/wrapper')
        with self.assertRaises(manage.ConvergenceError):
            self.call('apply')
        fresh = self.call('plan')
        self.assertTrue(fresh['requires_reconciliation'])
        self.assertEqual(self.call('apply', fresh)['changed'], 0)
        self.assertEqual(core.Journal(self.p['state']).head()['event'], 'reconciled')
        self.assertEqual(snapshot(self.root), before)

    def test_frozen_controller_cannot_hold_target_locks(self):
        self.initial()
        before = snapshot(self.root)
        end = 'raise SystemExit(sys.modules["infra_pi_convergence"].main())\n'
        program = self.program.replace(end, 'm.CONTROLLER_TIMEOUT=1\n' + end)
        request = {'host': self.host, 'phase': 'apply', 'manifest': self.manifest,
                   'source_sha256': 'a' * 64, 'expected_sha256': None}
        proc = subprocess.Popen([*self.target['ssh'], 'python3 -I -c ' + shlex.quote(program)],
                                stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        try:
            proc.stdin.write(json.dumps(request).encode() + b'\n')
            proc.stdin.flush()
            self.assertEqual(json.loads(proc.stdout.readline())['event'], 'ready')
            # Le contrôleur se fige : stdin reste ouvert, aucune réponse.
            self.assertEqual(proc.wait(timeout=15), 2)
            error = json.loads(proc.stdout.readline())
        finally:
            proc.stdin.close()
            proc.stdout.close()
            if proc.poll() is None:
                proc.kill()
                proc.wait()
        self.assertEqual((error['event'], error['reason']), ('error', 'controller-timeout'))
        with pi.locked(self.p):
            pass
        self.assertEqual(snapshot(self.root), before)
        self.assertEqual(core.Journal(self.p['state']).head()['event'], 'finished')

    def test_live_profile_rewrite_between_plan_and_apply_is_not_stale(self):
        self.initial()
        value = self.call('plan')
        _, agent = pi.account_paths(self.target['accounts'][0], self.root)
        data = json.loads((agent / 'settings.json').read_text())
        data['theme'] = 'fixture'
        (agent / 'settings.json').write_text(json.dumps(data))
        (agent / 'sessions').mkdir()
        with patch.object(manage, 'bundle', side_effect=AssertionError('no artifact')):
            result = self.call('apply', value)
        self.assertEqual((result['state'], result['changed']), ('unchanged', 0))
        self.assertEqual(json.loads((agent / 'settings.json').read_text())['theme'], 'fixture')

    def test_remote_refusal_code_is_reported_without_raw_text(self):
        self.p['state'].mkdir(parents=True)
        (self.p['state'] / 'events.jsonl').write_text('{"secret": "never shown"\n')
        with self.assertRaises(manage.ConvergenceError) as failure:
            self.call('plan')
        self.assertEqual(str(failure.exception), 'remote-refused-invalid-journal')

    def test_target_identity_mismatch_refuses_before_lock_or_build(self):
        with patch.object(manage, 'control_program', return_value=self.program), patch.object(manage, 'bundle', side_effect=AssertionError('no bundle')):
            with self.assertRaises(manage.ConvergenceError):
                manage.converge('not-this-host', self.target, self.release, 'apply')
        self.assertFalse(self.p['state'].exists())
        self.assertFalse(self.p['home'].exists())

    def test_transport_failure_is_not_an_empty_machine(self):
        self.target['ssh'] = ['false']
        with patch.object(manage, 'bundle', side_effect=AssertionError('no installation')):
            with self.assertRaises(manage.ConvergenceError):
                self.call('plan')
        self.assertFalse(self.p['releases'].exists())

    def test_disconnect_after_write_is_unknown_then_observed_not_replayed(self):
        self.initial()
        self.p['wrapper'].chmod(0o700)
        # L'effet est confirmé sur disque, mais la réponse finale est perdue.
        end = 'raise SystemExit(sys.modules["infra_pi_convergence"].main())\n'
        lost = self.program.replace(end, 'original=m.emit\ndef emit(v):\n if v.get("event")=="result":os._exit(7)\n original(v)\nm.emit=emit\n' + end)
        # os est dans l'espace bootstrap seulement via l'import explicite.
        lost = 'import os\n' + lost
        with patch.object(manage, 'bundle', side_effect=AssertionError('no artifact')):
            result = self.call('apply', program=lost)
            self.assertEqual(result['state'], 'unknown')
            fresh = self.call('plan')
            self.assertEqual(fresh['operations'], [])
            self.assertEqual(self.call('apply', fresh)['state'], 'unchanged')

    def test_second_read_under_lock_detects_external_drift(self):
        self.initial()
        self.p['wrapper'].chmod(0o700)
        end = 'raise SystemExit(sys.modules["infra_pi_convergence"].main())\n'
        program = self.program.replace(end, 'original=m.emit\ndef emit(v):\n original(v)\n if v.get("event")=="ready":p.paths()["wrapper"].chmod(0o600)\nm.emit=emit\n' + end)
        result = self.call('apply', program=program)
        self.assertEqual(result['state'], 'unknown')
        self.assertEqual(self.p['wrapper'].stat().st_mode & 0o777, 0o600)
        self.assertEqual(core.Journal(self.p['state']).head()['event'], 'finished')


if __name__ == '__main__':
    unittest.main()

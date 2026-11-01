#!/usr/bin/env python3
"""Remote dev checkouts follow <parent>/<project> and <parent>/<project>.<variant>."""
import importlib.util
import json
from pathlib import Path
import shlex
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('dev_shell', ROOT / 'ops/dev-shell/manage.py')
dev_shell = importlib.util.module_from_spec(spec)
spec.loader.exec_module(dev_shell)
WORKLOAD = ROOT / 'hosts/jasmine/services/mimirelation-dev'


class CheckoutLayoutTest(unittest.TestCase):
    def test_project_checkout_and_sibling_variants(self):
        cfg = {'repo': '/srv/mimirelation-dev/mimirelation', 'variants': ['pi-engine', 'epic-2']}
        self.assertEqual(dev_shell.checkout_layout(cfg), [
            '/srv/mimirelation-dev/mimirelation.pi-engine', '/srv/mimirelation-dev/mimirelation.epic-2'])
        self.assertEqual(dev_shell.checkout_layout({'repo': '/srv/mimibook/mimibook'}), [])

    def test_refuses_layouts_outside_the_convention(self):
        for cfg in [{'repo': '/srv/mimirelation-dev/repo'},
                    {'repo': '/srv/other-dev/mimirelation'},
                    {'repo': '/srv/mimirelation-dev/mimirelation.main'},
                    {'repo': '/srv/mimirelation-dev/mimirelation', 'variants': ['Pi_Engine']},
                    {'repo': '/srv/mimirelation-dev/mimirelation', 'variants': ['a.b']},
                    {'repo': '/srv/mimirelation-dev/mimirelation', 'variants': ['x', 'x']}]:
            with self.assertRaises(AssertionError, msg=cfg):
                dev_shell.checkout_layout(cfg)

    def test_jasmine_declarations_use_the_named_checkout(self):
        cfg = json.loads((WORKLOAD / 'dev-shell.json').read_text())
        dev_shell.checkout_layout(cfg)
        main = cfg['repo']
        active = ['launch.sh', 'shell.bash', 'context.md', 'check.py', 'manage.py',
                  'harmonize/90-remote-git-workspace.conf', 'harmonize/config.json']
        for name in active:
            text = (WORKLOAD / name).read_text()
            for old in ['/srv/mimirelation-dev/repo/', '/srv/mimirelation-dev/repo\n', "'/repo'", "/ 'repo'", '$ROOT/repo']:
                self.assertNotIn(old, text, name)
        dropin = (WORKLOAD / 'harmonize/90-remote-git-workspace.conf').read_text()
        self.assertIn('WorkingDirectory=' + main + '\n', dropin)
        backup = json.loads((WORKLOAD / 'harmonize/config.json').read_text())
        self.assertIn(main, backup['sources'])
        for variant in dev_shell.checkout_layout(cfg):
            self.assertIn(variant, backup['sources'], 'Variants carry unpublished work and must be backed up')

    def test_pi_variant_keeps_checkout_context_and_conversations_separate(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            (root / 'mimirelation').mkdir()
            (root / 'mimirelation.pi-engine').mkdir()
            fake_pi = root / 'fake-pi'
            fake_pi.write_text('#!/bin/sh\nprintf "%s\\n" "$PWD" "$@"\n')
            fake_pi.chmod(0o700)
            launcher = root / 'launch.sh'
            launcher.write_text((WORKLOAD / 'launch.sh').read_text().replace(
                'ROOT=/srv/mimirelation-dev', 'ROOT=' + shlex.quote(str(root))).replace(
                '/opt/infra/mimirelation-dev/node_modules/.bin/pi', shlex.quote(str(fake_pi))))
            def launch(*args):
                return subprocess.run(['sh', str(launcher), *args], capture_output=True, text=True)
            main = launch('--continue')
            variant = launch('--variant', 'pi-engine', '--continue')
            self.assertEqual(main.returncode, 0, main.stderr)
            self.assertEqual(variant.returncode, 0, variant.stderr)
            self.assertEqual(main.stdout.splitlines()[0], str(root / 'mimirelation'))
            self.assertEqual(variant.stdout.splitlines()[0], str(root / 'mimirelation.pi-engine'))
            self.assertIn(str(root / 'sessions') + '\n', main.stdout)
            self.assertIn(str(root / 'sessions/pi-engine') + '\n', variant.stdout)
            self.assertIn(str(root / 'experiment/context.md') + '\n', variant.stdout)
            self.assertNotIn(str(root / 'context.md') + '\n', variant.stdout)
            self.assertIn('--continue\n', variant.stdout)
            for arguments in [('--variant',), ('--variant', '../mimirelation')]:
                rejected = launch(*arguments)
                self.assertEqual(rejected.returncode, 2)
                self.assertEqual(rejected.stdout, '')

    def test_rename_runner_targets_the_declared_checkout(self):
        spec = importlib.util.spec_from_file_location('layout', WORKLOAD / 'layout/manage.py')
        layout = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(layout)
        content = layout.payload()
        runner = (WORKLOAD / 'layout/rename.py').read_text()
        main = json.loads((WORKLOAD / 'dev-shell.json').read_text())['repo']
        self.assertIn("NEW = ROOT / '" + Path(main).name + "'", runner)
        compile(runner, 'rename.py', 'exec')
        for path, f in content['files'].items():
            self.assertNotIn('/srv/mimirelation-dev/repo/', f['content'], path)
            self.assertNotIn('$ROOT/repo', f['content'], path)
        self.assertIn('/srv/mimirelation-dev/mimirelation)', content['files'][
            '/usr/local/libexec/mimirelation-prepare-backup-source']['content'])


if __name__ == '__main__':
    unittest.main()

#!/usr/bin/env python3
"""Exercise the real Git adoption on disposable repositories, never a live checkout."""
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

SOURCE = Path(__file__).resolve().parents[2] / 'hosts/jasmine/services/mimirelation-dev/experiment/link-worktree.py'
spec = importlib.util.spec_from_file_location('link_worktree', SOURCE)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class AdoptionTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='pi-engine-adoption ')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        self.main = self.root / 'project'
        self.experiment = self.root / 'project.pi-engine'
        self.state = self.root / 'evidence'
        self.state.mkdir()
        self.main.mkdir()
        module.git(self.main, 'init', '--initial-branch=main')
        module.git(self.main, 'config', 'user.name', 'Fixture')
        module.git(self.main, 'config', 'user.email', 'fixture@example.invalid')
        module.git(self.main, 'remote', 'add', 'origin', '/nonexistent/fixture')
        (self.main / 'staged.txt').write_text('base staged\n')
        (self.main / 'unstaged.txt').write_text('base unstaged\n')
        (self.main / '.gitignore').write_text('node_modules/\n')
        module.git(self.main, 'add', '.')
        module.git(self.main, 'commit', '-m', 'fixture')
        # An independent checkout with extra objects/refs, as on Jasmine.
        subprocess.run(['git', 'clone', '--no-hardlinks', str(self.main), str(self.experiment)],
                       check=True, capture_output=True)
        module.git(self.experiment, 'remote', 'set-url', 'origin', '/nonexistent/fixture')
        module.git(self.experiment, 'checkout', '-b', 'pi-engine-test')
        (self.experiment / 'staged.txt').write_text('staged change\n')
        module.git(self.experiment, 'add', 'staged.txt')
        (self.experiment / 'staged.txt').write_text('staged change plus unstaged\n')
        (self.experiment / 'unstaged.txt').write_text('dirty\n')
        (self.experiment / 'untracked space.txt').write_text('keep me\n')
        (self.experiment / 'executable').write_text('#!/bin/sh\nexit 0\n')
        (self.experiment / 'executable').chmod(0o755)
        (self.experiment / 'symlink').symlink_to('staged.txt')
        (self.experiment / 'node_modules').mkdir()
        (self.experiment / 'node_modules/keep-ignored').write_text('keep ignored\n')
        tree = module.git(self.experiment, 'write-tree').decode().strip()
        self.ref = 'refs/pi-checkpoint-local/old-worktree/session/attempt/before/index'
        module.git(self.experiment, 'update-ref', self.ref, tree)
        journals = self.experiment / '.git/pi-checkpoint-local'
        journals.mkdir()
        self.journal = {'version': 1, 'root': '~/code/mimirelation',
                        'records': [{'prefix': self.ref.rsplit('/before/', 1)[0],
                                     'before': {'tree': tree, 'indexTree': tree}}],
                        'redo': [], 'transaction': None}
        (journals / 'session.json').write_text(json.dumps(self.journal))

    def test_adopts_without_overwriting_files_index_refs_or_checkpoints(self):
        before = module.preflight(self.main, self.experiment)
        phases = []
        private = module.adopt(self.main, self.experiment, self.state, before,
                               lambda phase, **facts: phases.append(phase))
        self.assertEqual(phases[-1], 'git-verified')
        self.assertEqual(module.git_state(self.experiment), before['experiment'])
        self.assertEqual(module.git_state(self.main), before['main'])
        self.assertEqual(module.refs(self.main)[self.ref], before['experimentRefs'][self.ref])
        self.assertEqual((self.experiment / 'node_modules/keep-ignored').read_text(), 'keep ignored\n')
        self.assertEqual((self.experiment / 'symlink').readlink(), Path('staged.txt'))
        updated = json.loads((private / 'pi-checkpoint-local/session.json').read_text())
        self.assertEqual(updated, {**self.journal, 'root': str(self.experiment)})
        self.assertEqual(json.loads((self.state / 'original.git/pi-checkpoint-local/session.json').read_text()),
                         self.journal)
        # Prove an isolated copy can repair both pointers without accessing the
        # live common directory, using the exact post-backup restoration method.
        restored = self.root / 'isolated'
        a, b = restored / 'project', restored / 'project.pi-engine'
        shutil.copytree(self.main, a, symlinks=True)
        shutil.copytree(self.experiment, b, symlinks=True)
        admin = a / '.git/worktrees' / private.name
        (b / '.git').write_text('gitdir: ' + str(admin) + '\n')
        (admin / 'gitdir').write_text(str(b / '.git') + '\n')
        module.git(a, 'worktree', 'repair', str(b))
        self.assertEqual(Path(module.git(b, 'rev-parse', '--git-common-dir').decode().strip()).resolve(), a / '.git')
        self.assertEqual(module.git_state(b), before['experiment'])
        self.assertEqual(module.file_graph(b), before['experimentFiles'])
        self.assertEqual(module.git_state(self.experiment), before['experiment'])

    def test_conflicting_ref_refuses_before_mutation(self):
        head = module.git(self.main, 'rev-parse', 'HEAD').decode().strip()
        module.git(self.main, 'update-ref', self.ref, head)
        before = module.file_graph(self.experiment / '.git', excluded=set())
        with self.assertRaisesRegex(AssertionError, 'Ref conflict'):
            module.preflight(self.main, self.experiment)
        self.assertTrue((self.experiment / '.git').is_dir())
        self.assertEqual(module.file_graph(self.experiment / '.git', excluded=set()), before)

    def test_checkpoint_lock_or_transaction_refuses(self):
        lock = self.experiment / '.git/pi-checkpoint-local/active.lock'
        lock.mkdir()
        with self.assertRaises(AssertionError):
            module.preflight(self.main, self.experiment)
        lock.rmdir()
        data = {**self.journal, 'transaction': {'pending': True}}
        (lock.parent / 'session.json').write_text(json.dumps(data))
        with self.assertRaises(AssertionError):
            module.preflight(self.main, self.experiment)


if __name__ == '__main__':
    unittest.main()

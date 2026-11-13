#!/usr/bin/env python3
import copy
import importlib.util
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('workspace_plan', ROOT / 'ops/remote-workspace/plan.py')
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


def declaration(project, host):
    return {'schema_version': 1, 'host': {'name': host, 'ssh_target': 'root@' + host + '.example.net'},
            'project': project, 'runtime': {'pi': '/opt/pi/bin/pi', 'provider': 'clover', 'model': 'gpt-6-luna'},
            'variants': ['experiment'], 'gitea': {'origin': 'gitea@git.example.net:owner/' + project + '.git',
              'ssh_key': '/var/lib/credentials/' + project + '/id_ed25519', 'known_hosts': '/etc/ssh/ssh_known_hosts',
              'api_config': '/var/lib/credentials/' + project + '/tea.json'},
            'backup': {'restic_config': '/etc/restic/config', 'state': '/var/lib/backup/' + project,
                       'keep_daily': 7, 'keep_weekly': 4}}


class WorkspacePlanTests(unittest.TestCase):
    def test_two_workloads_are_separate_and_agent_independent(self):
        first = module.render(declaration('alpha', 'jasmine'))
        second = module.render(declaration('beta', 'aster'))
        self.assertEqual(first['checkouts'], ['/srv/alpha-dev/alpha', '/srv/alpha-dev/alpha.experiment'])
        self.assertEqual(second['backup']['sources'], ['/srv/beta-dev/beta', '/srv/beta-dev/beta.experiment',
                                                        '/srv/beta-dev/sessions', '/srv/beta-dev/profile'])
        self.assertIn('IdentityAgent=none', first['git']['ssh_command'])
        self.assertIn('StrictHostKeyChecking=yes', first['git']['ssh_command'])
        self.assertEqual(first['effects'], [])
        self.assertNotIn('api_token', str(first))

    def test_rejects_ambiguous_or_unsafe_input(self):
        base = declaration('alpha', 'jasmine')
        invalid = []
        c = copy.deepcopy(base); c['variants'] = ['exp', 'exp']; invalid.append(c)
        c = copy.deepcopy(base); c['project'] = '../alpha'; invalid.append(c)
        c = copy.deepcopy(base); c['gitea']['ssh_key'] = '/srv/alpha-dev/profile/private'; invalid.append(c)
        c = copy.deepcopy(base); c['gitea']['api_token'] = 'secret'; invalid.append(c)
        c = copy.deepcopy(base); c['host']['ssh_target'] = 'root@bad;command'; invalid.append(c)
        c = copy.deepcopy(base); c['backup']['keep_daily'] = True; invalid.append(c)
        c = copy.deepcopy(base); c['gitea']['origin'] = 'https://user:secret@example.net/repo'; invalid.append(c)
        for c in invalid:
            with self.subTest(c=c), self.assertRaises(module.DeclarationError):
                module.render(c)


if __name__ == '__main__':
    unittest.main()

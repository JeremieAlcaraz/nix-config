#!/usr/bin/env python3
"""Static preparation checks only. No host access or mutation authorization."""
import json
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parent
EXPECTED_SHA = 'df450af89261115ef9f9e3830c3eeb2cc9213b63c720b1af623cb5dcbe2e02de'

class PreparationTests(unittest.TestCase):
    def setUp(self):
        self.plan = json.loads((ROOT / 'node-upgrade-98.plan.json').read_text())
        self.config = dict(line.split('=', 1) for line in
                           (ROOT / 'runtime-versions.conf').read_text().splitlines())

    def test_exact_official_node_pin_matches_declaration(self):
        self.assertEqual(self.plan['version'], '22.23.3')
        self.assertEqual(self.config['NODE_VERSION'], self.plan['version'])
        self.assertEqual(self.plan['sha256'], EXPECTED_SHA)
        self.assertEqual(self.config['NODE_LINUX_X64_SHA256'], EXPECTED_SHA)
        self.assertEqual(self.plan['archive'], 'node-v22.23.3-linux-x64.tar.xz')
        self.assertEqual(self.plan['url'], 'https://nodejs.org/dist/v22.23.3/' + self.plan['archive'])
        self.assertEqual(self.plan['checksumSource'], 'https://nodejs.org/dist/v22.23.3/SHASUMS256.txt')
        self.assertGreaterEqual(tuple(map(int, self.plan['version'].split('.'))), (22, 23, 1))

    def test_other_binary_pins_unchanged(self):
        self.assertEqual(self.config['POCKETBASE_VERSION'], '0.38.1')
        self.assertEqual(self.config['PROCESS_COMPOSE_VERSION'], '1.116.0')
        self.assertEqual(self.config['PROCESS_COMPOSE_LINUX_AMD64_SHA256'],
                         'f3550750dd17c3d0d5e378aa6239b87ee8405dd0eeb460a83b8cc03ef48a87fb')
        self.assertEqual(len(self.config), 5)

    def test_fixed_target_and_no_claim_of_observed_version(self):
        self.assertEqual(self.plan['target'], {'host': 'jasmine', 'ctid': 157, 'architecture': 'linux-x64'})
        self.assertIsNone(self.plan['observedPreviousVersion'])
        self.assertEqual(self.plan['declaredPreviousVersion'], '22.14.0')
        self.assertEqual(self.plan['installation'], '/opt/infra/mimirelation/node')
        self.assertEqual(self.plan['profile'], 'process-compose.security.yml')
        self.assertEqual(self.plan['dataDirectory'], '/var/lib/mimirelation/pb_data')

    def test_preparation_is_not_execution_or_consent(self):
        self.assertEqual(self.plan['status'], 'prepared_not_executable')
        self.assertIn('not executable', self.plan['blocker'])
        import hashlib
        self.assertEqual(hashlib.sha256((ROOT / self.plan['nodeJob']).read_bytes()).hexdigest(), self.plan['nodeJobSha256'])
        for key in ('nodeOnly', 'preservePreviousDistribution',
                    'requireStoppedSnapshotAndIsolatedRestore', 'requireFreshPinnedNativeApproval'):
            self.assertIs(self.plan[key], True)
        for key in ('allowDependencyInstall', 'allowMigration', 'allowCredentialReadOrRotation',
                    'allowAutomaticRestoreOrReplay'):
            self.assertIs(self.plan[key], False)
        doc = (ROOT / 'node-upgrade-98.md').read_text()
        self.assertIn('Ne pas lancer `install-runtime.sh`', doc)
        self.assertIn('confirmation humaine fraîche', doc)
        self.assertIn('deux renommages ne constituent pas une transaction atomique', doc)
        self.assertIn('tests de panne', doc)

if __name__ == '__main__':
    unittest.main()

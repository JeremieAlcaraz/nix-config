#!/usr/bin/env python3
"""Exercise the declarative A2A settings without accessing live YAML or 1Password."""
import importlib.util
import json
from pathlib import Path
import unittest

from ruamel.yaml import YAML

ROOT = Path(__file__).resolve().parents[2]
SERVICE = ROOT / 'hosts/marigold/services/hermes-a2a'
SPEC = importlib.util.spec_from_file_location('configure', SERVICE / 'configure.py')
configure = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(configure)
SETTINGS = json.loads((SERVICE / 'settings.json').read_text())


class ConfigureTest(unittest.TestCase):
    def test_hyacinth_preserves_telegram_tools_and_does_not_declare_inbound(self):
        source = 'platform_toolsets: {telegram: [browser, clarify], cli: [file]}\n'
        result, changes = configure.render('hyacinth', source, SETTINGS)
        doc = YAML(typ='safe').load(result)
        self.assertEqual(doc['platform_toolsets']['telegram'], ['browser', 'clarify', 'a2a'])
        self.assertEqual(doc['platform_toolsets']['cli'], ['file'])
        self.assertNotIn('gateway', doc)
        self.assertEqual(doc['a2a_agents']['marigold']['auth']['token'], '${HERMES_A2A_MARIGOLD_TOKEN}')
        self.assertTrue(changes)
        self.assertEqual(configure.render('hyacinth', result, SETTINGS), (result, []))

    def test_marigold_restricts_a2a_to_probe_and_preserves_existing_plugins(self):
        source = 'plugins: {enabled: [existing]}\nplatform_toolsets: {cli: [file]}\n'
        result, changes = configure.render('marigold', source, SETTINGS)
        doc = YAML(typ='safe').load(result)
        self.assertEqual(doc['plugins']['enabled'], ['existing', 'codex-smoke'])
        self.assertEqual(doc['platform_toolsets']['a2a'], ['marigold_codex_smoke'])
        self.assertEqual(doc['platform_toolsets']['cli'], ['file'])
        # Plugin toolsets absent from known_plugin_toolsets would be enabled by default on A2A.
        self.assertIn('phone-harness', doc['known_plugin_toolsets']['a2a'])
        self.assertTrue(changes)
        self.assertEqual(configure.render('marigold', result, SETTINGS), (result, []))

    def test_malformed_or_already_managed_routes_fail_closed(self):
        for role, text in [
            ('hyacinth', 'platform_toolsets: {}\n'),
            ('hyacinth', 'a2a_agents: {marigold: {url: wrong}}\nplatform_toolsets: {telegram: []}\n'),
            ('marigold', 'platforms: {a2a: {enabled: true}}\n'),
            ('marigold', 'platform_toolsets: {a2a: [terminal]}\n'),
            ('marigold', 'plugins: {disabled: [codex-smoke]}\n'),
        ]:
            with self.subTest(role=role, text=text), self.assertRaises(ValueError):
                configure.render(role, text, SETTINGS)

    def test_env_declares_loopback_and_peer_auth(self):
        env = SETTINGS['marigold_env']
        self.assertEqual(env['A2A_HOST'], '127.0.0.1')
        self.assertEqual(env['A2A_PORT'], '9901')
        self.assertEqual(env['A2A_TRUSTED_PEERS'], 'hyacinth')
        self.assertEqual(env['A2A_ALLOW_ALL_USERS'], 'false')
        self.assertNotIn('A2A_PEER_TOKENS', env)
        self.assertTrue(SETTINGS['token_ref'].startswith('op://'))


if __name__ == '__main__':
    unittest.main()

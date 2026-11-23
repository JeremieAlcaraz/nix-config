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
TSPEC = importlib.util.spec_from_file_location('teardown', SERVICE / 'teardown.py')
teardown = importlib.util.module_from_spec(TSPEC)
TSPEC.loader.exec_module(teardown)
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
        # #907: browser_exec needs terminal; never browser (raw CDP/vault). Deny floor guards the terminal.
        self.assertEqual(doc['platform_toolsets']['a2a'], ['marigold_codex_smoke', 'browser-use', 'terminal'])
        self.assertIn('sudo *', doc['approvals']['deny'])
        self.assertEqual(doc['platform_toolsets']['cli'], ['file'])
        # Plugin toolsets absent from known_plugin_toolsets would be enabled by default on A2A.
        self.assertIn('phone-harness', doc['known_plugin_toolsets']['a2a'])
        self.assertTrue(changes)
        self.assertEqual(configure.render('marigold', result, SETTINGS), (result, []))

    def test_marigold_upgrades_906_probe_only_list_to_907(self):
        source = ('plugins: {enabled: [codex-smoke]}\n'
                  'gateway: {platforms: {a2a: {enabled: true, extra: {advertised_toolsets: [marigold_codex_smoke]}}}}\n'
                  'platform_toolsets: {a2a: [marigold_codex_smoke]}\n')
        result, changes = configure.render('marigold', source, SETTINGS)
        doc = YAML(typ='safe').load(result)
        self.assertEqual(doc['platform_toolsets']['a2a'], ['marigold_codex_smoke', 'browser-use', 'terminal'])
        self.assertIn('platform_toolsets.a2a', changes)

    def test_hyacinth_replaces_only_superseded_timeout(self):
        source = ('a2a_agents: {marigold: {url: "http://192.0.2.20:9900", auth: {type: bearer, token: "${HERMES_A2A_MARIGOLD_TOKEN}"}, timeout: 120}}\n'
                  'platform_toolsets: {telegram: [a2a]}\n')
        result, changes = configure.render('hyacinth', source, SETTINGS)
        self.assertEqual(YAML(typ='safe').load(result)['a2a_agents']['marigold']['timeout'], 300)
        self.assertEqual(changes, ['a2a_agents.marigold.timeout'])
        with self.assertRaises(ValueError):
            configure.render('hyacinth', source.replace('timeout: 120', 'timeout: 60'), SETTINGS)

    def test_malformed_or_already_managed_routes_fail_closed(self):
        for role, text in [
            ('hyacinth', 'platform_toolsets: {}\n'),
            ('hyacinth', 'a2a_agents: {marigold: {url: wrong}}\nplatform_toolsets: {telegram: []}\n'),
            ('marigold', 'platforms: {a2a: {enabled: true}}\n'),
            ('marigold', 'platform_toolsets: {a2a: [file]}\n'),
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


class TeardownTest(unittest.TestCase):
    def test_round_trip_restores_unrelated_config(self):
        for role, source in (
            ('hyacinth', 'platform_toolsets: {telegram: [browser, clarify], cli: [file]}\n'),
            ('marigold', 'plugins: {enabled: [phone-harness]}\napprovals: {mode: "off"}\n'),
        ):
            applied, _ = configure.render(role, source, SETTINGS)
            removed, changes = teardown.render(role, applied, SETTINGS)
            self.assertTrue(changes)
            self.assertEqual(YAML(typ='safe').load(removed), YAML(typ='safe').load(source))
            self.assertEqual(teardown.render(role, removed, SETTINGS), (removed, []))

    def test_refuses_foreign_deny_list(self):
        with self.assertRaises(ValueError):
            teardown.render('marigold', 'approvals: {deny: [rm *]}\n', SETTINGS)

    def test_env_strip_only_declared_keys(self):
        text, removed = teardown.strip_env('A=1\nA2A_PORT=9901\n# A2A_HOST=x\n', ['A2A_PORT', 'A2A_HOST'])
        self.assertEqual((text, removed), ('A=1\n# A2A_HOST=x\n', ['A2A_PORT']))


if __name__ == '__main__':
    unittest.main()

"""Wrapper contracts with synthetic files, routing, callback store and executable."""
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import unittest

WRAPPER = Path(__file__).resolve().parents[1] / 'services/hermes-gateway/bin/hermes-plannotator-annotate'


class WrapperContracts(unittest.TestCase):
    def run_wrapper(self, flags=(), routing=None):
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            (root / 'bin').mkdir()
            # Lock semantics are outside this environment/routing contract.
            flock = root / 'bin/flock'
            flock.write_text('#!/bin/sh\nexit 0\n'); flock.chmod(0o755)
            binary = root / 'bin/plannotator'
            binary.write_text('''#!/usr/bin/env python3
import json, os, time
print(json.dumps({"public_url": os.environ.get("PLANNOTATOR_PUBLIC_URL"), "port": os.environ.get("PLANNOTATOR_PORT"), "remote": os.environ.get("PLANNOTATOR_REMOTE"), "callback_configured": all(os.environ.get(k) for k in ("PLANNOTATOR_CALLBACK_URL", "PLANNOTATOR_CALLBACK_SESSION_ID", "PLANNOTATOR_CALLBACK_TOKEN"))}), flush=True)
if os.environ.get("PLANNOTATOR_CALLBACK_SESSION_ID"): time.sleep(30)
'''); binary.chmod(0o755)
            (root / 'gateway').mkdir()
            (root / 'gateway/__init__.py').write_text('')
            (root / 'gateway/plannotator_callbacks.py').write_text('''from pathlib import Path
import os, json
class PlannotatorCallbackStore:
    def create_session(self, **kwargs):
        root = Path(os.environ["HERMES_HOME"]); root.mkdir(parents=True, exist_ok=True)
        (root / "routing.json").write_text(json.dumps(kwargs["routing"]))
        return {"id": "pln_synthetic"}, "synthetic-token"
    def _path(self, sid): return Path(os.environ["HERMES_HOME"]) / (sid + ".json")
''')
            document = root / 'synthetic.md'; document.write_text('# Synthetic wrapper test\n')
            env = os.environ.copy()
            for key in list(env):
                if key.startswith(('HERMES_PLANNOTATOR_', 'HERMES_SESSION_', 'PLANNOTATOR_CALLBACK_')) or key in ('TELEGRAM_HOME_CHANNEL', 'PLANNOTATOR_PUBLIC_URL'):
                    env.pop(key)
            origin = 'https://plannotator.test.example/'
            env.update(PATH=str(root / 'bin') + os.pathsep + env['PATH'], PYTHONPATH=str(root),
                       HERMES_HOME=str(root / 'runtime'), HERMES_PLANNOTATOR_URL=origin,
                       HERMES_PLANNOTATOR_BIN=str(binary), HERMES_PLANNOTATOR_PYTHON=sys.executable,
                       HERMES_PLANNOTATOR_ALLOWED_ROOTS=str(root), HERMES_PLANNOTATOR_LOCK=str(root / 'session.lock'),
                       HERMES_PLANNOTATOR_PORT='19432')
            env.update(routing or {})
            result = subprocess.run(['bash', str(WRAPPER), *flags, str(document)], env=env,
                                    capture_output=True, text=True, timeout=8)
            payload = json.loads(result.stdout)
            pid = payload.get('pid')
            try:
                observed = None
                if payload.get('async'):
                    observed = json.loads((root / 'runtime/plannotator-sessions/logs/pln_synthetic.stdout.log').read_text())
                elif result.returncode == 0:
                    observed = payload
                route_file = root / 'runtime/routing.json'
                route = json.loads(route_file.read_text()) if route_file.exists() else None
                return result.returncode, payload, observed, route
            finally:
                if pid is not None:
                    try: os.kill(pid, signal.SIGTERM)
                    except ProcessLookupError: pass

    def test_default_uses_current_telegram_chat_and_topic(self):
        code, payload, child, route = self.run_wrapper(routing={
            'HERMES_SESSION_PLATFORM': 'telegram', 'HERMES_SESSION_CHAT_ID': '-10012345',
            'HERMES_SESSION_THREAD_ID': '17', 'TELEGRAM_HOME_CHANNEL': '99999'})
        self.assertEqual(code, 0)
        self.assertEqual((payload['decision'], payload['async']), ('pending', True))
        self.assertIn(payload['session_id'], payload['url'])
        self.assertEqual(route, {'platform': 'telegram', 'chat_id': '-10012345', 'thread_id': '17'})
        self.assertTrue(child['callback_configured'])
        self.assertEqual(child['public_url'], 'https://plannotator.test.example/')
        self.assertEqual((child['remote'], child['port']), ('1', '19432'))

    def test_explicit_async_and_chat_override_do_not_inherit_other_chat_topic(self):
        code, payload, child, route = self.run_wrapper(('--async',), {
            'HERMES_PLANNOTATOR_CALLBACK_CHAT_ID': '-10054321',
            'HERMES_SESSION_PLATFORM': 'telegram', 'HERMES_SESSION_CHAT_ID': '-10012345',
            'HERMES_SESSION_THREAD_ID': '17'})
        self.assertEqual(code, 0)
        self.assertEqual(route, {'platform': 'telegram', 'chat_id': '-10054321'})
        self.assertTrue(child['callback_configured'])

    def test_explicit_sync_preserves_origin_without_callback(self):
        code, payload, child, route = self.run_wrapper(('--sync',))
        self.assertEqual(code, 0)
        self.assertEqual(child['public_url'], 'https://plannotator.test.example/')
        self.assertFalse(child['callback_configured'])
        self.assertIsNone(route)

    def test_missing_routing_refuses_before_starting_server(self):
        code, payload, child, route = self.run_wrapper()
        self.assertNotEqual(code, 0)
        self.assertEqual(payload['decision'], 'error')
        self.assertIn('verified Telegram routing', payload['error'])
        self.assertIsNone(child); self.assertIsNone(route)

    def test_non_telegram_session_cannot_become_telegram_destination(self):
        code, payload, child, route = self.run_wrapper(routing={
            'HERMES_SESSION_PLATFORM': 'api_server', 'HERMES_SESSION_CHAT_ID': '12345'})
        self.assertNotEqual(code, 0)
        self.assertIsNone(route)

    def test_invalid_topic_refuses_before_registration(self):
        code, payload, child, route = self.run_wrapper(routing={
            'HERMES_SESSION_PLATFORM': 'telegram', 'HERMES_SESSION_CHAT_ID': '-10012345',
            'HERMES_SESSION_THREAD_ID': 'wrong'})
        self.assertNotEqual(code, 0)
        self.assertIsNone(route)

    def test_legacy_home_destination_and_explicit_topic(self):
        code, payload, child, route = self.run_wrapper(routing={
            'TELEGRAM_HOME_CHANNEL': '12345', 'HERMES_PLANNOTATOR_CALLBACK_THREAD_ID': '8'})
        self.assertEqual(code, 0)
        self.assertEqual(route, {'platform': 'telegram', 'chat_id': '12345', 'thread_id': '8'})


if __name__ == '__main__':
    unittest.main()

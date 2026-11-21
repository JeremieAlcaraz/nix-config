#!/usr/bin/env python3
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import unittest
from unittest.mock import patch

SOURCE = (Path(__file__).resolve().parents[2]
          / 'hosts/marigold/services/hermes-a2a/codex-smoke/__init__.py')
SPEC = importlib.util.spec_from_file_location('codex_smoke', SOURCE)
smoke = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(smoke)
TEST_ID = 't906-012345abcdef'
MARKER = 'MARIGOLD_CODEX_OK:' + TEST_ID


def response(*, marker=MARKER, tool=False, returncode=0):
    events = [
        {'type': 'thread.started'},
        {'type': 'item.completed', 'item': {'type': 'agent_message', 'text': marker}},
        {'type': 'turn.completed'},
    ]
    if tool:
        events.insert(1, {'type': 'item.completed', 'item': {'type': 'command_execution'}})
    return subprocess.CompletedProcess([], returncode, '\n'.join(map(json.dumps, events)))


class CodexSmokeTest(unittest.TestCase):
    @patch.object(smoke.subprocess, 'run')
    def test_rejects_non_synthetic_input_before_launch(self, run):
        for args in ({}, {'test_id': 'not-an-id'}, {'test_id': TEST_ID, 'prompt': 'anything'}):
            self.assertEqual(json.loads(smoke.probe(args))['status'], 'invalid_test_id')
        run.assert_not_called()

    @patch.object(smoke.subprocess, 'run', return_value=response())
    def test_verified_child_uses_fixed_arguments_and_scrubbed_environment(self, run):
        with patch.dict(os.environ, {'A2A_PEER_TOKENS': 'example-not-a-real-credential'}):
            self.assertEqual(json.loads(smoke.probe({'test_id': TEST_ID})), {'ok': True, 'receipt': MARKER})
        argv = run.call_args.args[0]
        opts = run.call_args.kwargs
        self.assertEqual(argv[0], '/opt/homebrew/bin/codex')
        self.assertEqual(argv[argv.index('--sandbox') + 1], 'read-only')
        self.assertIn('--ephemeral', argv)
        self.assertIn('--ignore-user-config', argv)
        self.assertEqual(set(opts['env']), {'HOME', 'PATH', 'LANG'})
        self.assertEqual(opts['timeout'], 60)
        self.assertFalse(Path(opts['cwd']).exists())

    @patch.object(smoke.subprocess, 'run')
    def test_rejects_wrong_reply_tool_use_and_failed_process(self, run):
        for stub in (response(marker='wrong'), response(tool=True), response(returncode=1),
                     subprocess.CompletedProcess([], 0, 'not JSON')):
            run.return_value = stub
            self.assertEqual(json.loads(smoke.probe({'test_id': TEST_ID}))['status'], 'unverified')

    @patch.object(smoke.subprocess, 'run', side_effect=subprocess.TimeoutExpired('codex', 60))
    def test_timeout_is_bounded_and_not_retried(self, run):
        self.assertEqual(json.loads(smoke.probe({'test_id': TEST_ID}))['status'], 'timeout')
        run.assert_called_once()


if __name__ == '__main__':
    unittest.main()

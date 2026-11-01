import base64
import importlib.util
import json
from pathlib import Path
import unittest
from unittest.mock import patch
from types import SimpleNamespace

ROOT = Path(__file__).parent
spec = importlib.util.spec_from_file_location('diagnostic', ROOT / 'chat-v2-diagnostics-99.py')
D = importlib.util.module_from_spec(spec)
spec.loader.exec_module(D)

class Tests(unittest.TestCase):
    def test_static_coordinates_without_exception_or_locals(self):
        space = {}
        exec(compile("def verify_chat_off():\n secret='never-export-this'\n raise TimeoutError(secret)\n", 'immutable-chat99-v2', 'exec'), space)
        try:
            space['verify_chat_off']()
        except Exception as error:
            out = D.failure(error)
        self.assertEqual(out['kind'], 'TimeoutError')
        self.assertEqual(out['frames'], [dict(unit='job', function='verify_chat_off', line=3)])
        self.assertNotIn('never-export', json.dumps(out))

    def test_unknown_kind_and_frames_are_suppressed(self):
        try:
            raise RuntimeError('private value')
        except Exception as error:
            out = D.failure(error)
        self.assertEqual(out['kind'], 'OtherError')
        self.assertEqual(out['frames'], [])
        self.assertNotIn('private', json.dumps(out))

    def test_real_job_pinned_only_preflight_dispatched(self):
        job = (ROOT / 'chat-rollout-99-v2.py').read_bytes()
        manifest = Path('~/code/agents/harness/pi/extensions/pi-mimirelation-rollout/chat-99-source.json').read_text()
        payload = dict(job=base64.b64encode(job).decode(), helper='fixture', manifest=manifest)
        calls = []
        def fake_exec(code, namespace):
            namespace['H'] = None
            namespace['main'] = lambda p: calls.append(p)
        with patch('builtins.exec', side_effect=fake_exec):
            self.assertEqual(D.main(payload)['status'], 'preflight_ready')
        self.assertEqual(calls, [dict(helper='fixture', manifest=manifest, phase='preflight')])
        with self.assertRaises(ValueError):
            D.main(dict(payload, credential='forbidden'))
        with self.assertRaises(ValueError):
            D.main(dict(payload, job=base64.b64encode(b'changed').decode()))

    def test_safe_reason_only(self):
        class Refused(Exception): pass
        self.assertEqual(D.failure(Refused('safe_reason'), SimpleNamespace(Refused=Refused))['reason'], 'safe_reason')
        self.assertEqual(D.failure(Refused('private / path'), SimpleNamespace(Refused=Refused))['reason'], 'unexpected_preflight_exception')

if __name__ == '__main__': unittest.main()

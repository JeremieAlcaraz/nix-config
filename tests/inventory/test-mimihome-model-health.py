#!/usr/bin/env python3
"""Offline contract tests for the model-health block shipped to Heather."""
import contextlib
import io
import json
from pathlib import Path
import re
import unittest
from unittest.mock import patch

SOURCE = Path(__file__).resolve().parents[2] / 'hosts/heather/services/mimihome/check-runtime.sh'
CODE = re.search(r"python3 - <<'PY_MODELS'\n(.*?)\nPY_MODELS", SOURCE.read_text(), re.S).group(1)
TOKEN = 'PRIVATE-CANARY-TRANSIENT-PB-TOKEN-NOT-A-REAL-SECRET'

class ModelHealthTests(unittest.TestCase):
    def run_probe(self, models=None, token=TOKEN, fail_models=False, provider='pi'):
        calls = []
        def urlopen(request, timeout):
            self.assertEqual(timeout, 20)
            if isinstance(request, str):
                self.assertEqual(request, 'http://127.0.0.1:8091/api/dev-session')
                calls.append('session')
                return io.BytesIO(json.dumps({'token': token}).encode())
            self.assertEqual(request.full_url, 'http://127.0.0.1:8091/api/models')
            self.assertEqual(request.get_header('Authorization'), 'Bearer ' + TOKEN)
            calls.append('authenticated-models')
            if fail_models:
                raise RuntimeError('raw failure containing ' + TOKEN)
            return io.BytesIO(json.dumps({'provider': provider, 'models': models}).encode())
        output = io.StringIO()
        with patch('urllib.request.urlopen', urlopen), contextlib.redirect_stdout(output), contextlib.redirect_stderr(output):
            try:
                exec(compile(CODE, str(SOURCE), 'exec'), {})
            except SystemExit as error:
                self.assertNotIn(TOKEN, str(error))
                self.assertNotIn(TOKEN, output.getvalue())
                return False, calls
        self.assertEqual(output.getvalue(), '')
        return True, calls

    def test_new_authenticated_catalog(self):
        self.assertEqual(self.run_probe([{'id': 'clover/fixture', 'selectable': True}]), (True, ['session', 'authenticated-models']))

    def test_old_catalog_remains_compatible(self):
        self.assertTrue(self.run_probe([{'id': 'clover/fixture'}])[0])

    def test_no_selectable_model_refuses(self):
        self.assertFalse(self.run_probe([{'selectable': False}])[0])

    def test_empty_catalog_refuses(self):
        self.assertFalse(self.run_probe([])[0])

    def test_wrong_provider_refuses(self):
        self.assertFalse(self.run_probe([{'selectable': True}], provider='other')[0])

    def test_invalid_session_never_reads_catalog(self):
        self.assertEqual(self.run_probe(token='short'), (False, ['session']))

    def test_errors_do_not_reveal_tokens(self):
        self.assertFalse(self.run_probe(fail_models=True)[0])

if __name__ == '__main__':
    unittest.main()

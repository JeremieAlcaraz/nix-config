#!/usr/bin/env python3
import contextlib
import importlib.util
import io
import json
import tempfile
import unittest
import urllib.error
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/tailscale/ts-service-remove.py"
spec = importlib.util.spec_from_file_location("ts_service_remove", SCRIPT)
if spec is None or spec.loader is None:
    raise RuntimeError(f"cannot load {SCRIPT}")
remove = importlib.util.module_from_spec(spec)
spec.loader.exec_module(remove)


class ServiceRemovalTests(unittest.TestCase):
    def test_requires_tombstoned_non_active_service(self):
        with tempfile.TemporaryDirectory() as directory:
            config = Path(directory) / "services.json"
            with mock.patch.object(remove, "SERVICES_FILE", config):
                config.write_text(json.dumps({"services": [], "removedServices": ["retired"]}))
                remove.require_tombstone("retired")

                config.write_text(json.dumps({"services": [{"name": "retired"}], "removedServices": ["retired"]}))
                with contextlib.redirect_stderr(io.StringIO()):
                    with self.assertRaises(SystemExit):
                        remove.require_tombstone("retired")

                config.write_text(json.dumps({"services": [], "removedServices": []}))
                with contextlib.redirect_stderr(io.StringIO()):
                    with self.assertRaises(SystemExit):
                        remove.require_tombstone("retired")

    def test_request_json_accepts_empty_success_and_not_found(self):
        response = mock.MagicMock()
        response.__enter__.return_value.status = 204
        response.__enter__.return_value.read.return_value = b""
        with mock.patch("urllib.request.urlopen", return_value=response):
            self.assertEqual(remove.request_json("https://example.invalid", "token", "DELETE"), (204, None))

        error = urllib.error.HTTPError("https://example.invalid", 404, "not found", {}, None)
        with mock.patch("urllib.request.urlopen", side_effect=error):
            self.assertEqual(remove.request_json("https://example.invalid", "token"), (404, None))


if __name__ == "__main__":
    unittest.main()

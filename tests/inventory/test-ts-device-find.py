#!/usr/bin/env python3
"""Offline fixtures for the Tailscale device-find read-only helper."""
from __future__ import annotations

import importlib.util
import io
import json
import sys
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/tailscale/ts-device-find.py"

spec = importlib.util.spec_from_file_location("ts_device_find", SCRIPT)
assert spec and spec.loader
module = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = module
spec.loader.exec_module(module)


class FakeResponse:
    def __init__(self, payload: bytes):
        self._payload = payload

    def read(self):
        return self._payload

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False


def run_main(argv: list[str]) -> tuple[int, str, str]:
    stdout, stderr = io.StringIO(), io.StringIO()
    old_argv = sys.argv
    sys.argv = ["ts-device-find.py"] + argv
    try:
        with mock.patch("sys.stdout", stdout), mock.patch("sys.stderr", stderr):
            try:
                code = module.main()
            except SystemExit as exc:
                code = exc.code or 0
    finally:
        sys.argv = old_argv
    return code, stdout.getvalue(), stderr.getvalue()


def fake_secrets(_path=None):
    return {
        "tailscale_oauth_client_id": "fake-client",
        "tailscale_oauth_client_secret": "fake-secret",
        "tailscale_tailnet": "fake-tailnet",
    }


def make_urlopen(devices: list[dict]):
    def urlopen(req, timeout=20):
        url = req.full_url
        if url.endswith("/oauth/token"):
            return FakeResponse(json.dumps({"access_token": "fake-token"}).encode())
        if url.endswith("/devices"):
            return FakeResponse(json.dumps({"devices": devices}).encode())
        raise AssertionError(f"unexpected request: {req.get_method()} {url}")

    return urlopen


def main() -> None:
    devices = [
        {"id": "nExisting11CNTRL", "hostname": "anemone", "name": "anemone.example.ts.net"},
        {"id": "nTestOwned11CNTRL", "hostname": "anemone-cert-1", "name": "anemone-cert-1.example.ts.net"},
    ]

    with mock.patch.object(module, "decrypt_common_secrets", fake_secrets), mock.patch(
        "urllib.request.urlopen", make_urlopen(devices)
    ):
        code, out, err = run_main(["--hostname", "anemone-cert-1"])
        assert code == 0, err
        payload = json.loads(out)
        assert payload["id"] == "nTestOwned11CNTRL"

    # Absent device fails closed by default.
    with mock.patch.object(module, "decrypt_common_secrets", fake_secrets), mock.patch(
        "urllib.request.urlopen", make_urlopen(devices)
    ):
        code, out, err = run_main(["--hostname", "does-not-exist"])
        assert code != 0
        assert "no device found" in err

    # --allow-zero permits an absent device without treating it as an error.
    with mock.patch.object(module, "decrypt_common_secrets", fake_secrets), mock.patch(
        "urllib.request.urlopen", make_urlopen(devices)
    ):
        code, out, err = run_main(["--hostname", "does-not-exist", "--allow-zero"])
        assert code == 0, err
        assert out == ""

    # Two devices sharing a hostname must never be resolved automatically.
    ambiguous = devices + [{"id": "nDuplicate11CNTRL", "hostname": "anemone-cert-1", "name": "dup.example.ts.net"}]
    with mock.patch.object(module, "decrypt_common_secrets", fake_secrets), mock.patch(
        "urllib.request.urlopen", make_urlopen(ambiguous)
    ):
        code, out, err = run_main(["--hostname", "anemone-cert-1"])
        assert code != 0
        assert "refusing to pick" in err

    print("Tailscale device-find safety tests passed")


if __name__ == "__main__":
    main()

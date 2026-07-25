#!/usr/bin/env python3
"""Offline fixtures for the Tailscale device-delete safety wrapper."""
from __future__ import annotations

import importlib.util
import io
import json
import sys
import urllib.error
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/tailscale/ts-device-delete.py"

spec = importlib.util.spec_from_file_location("ts_device_delete", SCRIPT)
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
    sys.argv = ["ts-device-delete.py"] + argv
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


def make_urlopen(device: dict, deleted: list[str]):
    def urlopen(req, timeout=20):
        url = req.full_url
        if url.endswith("/oauth/token"):
            return FakeResponse(json.dumps({"access_token": "fake-token"}).encode())
        if req.get_method() == "GET" and "/device/" in url:
            device_id = url.rsplit("/", 1)[-1]
            if device_id != device["id"]:
                raise urllib.error.HTTPError(url, 404, "not found", {}, io.BytesIO(b"not found"))
            return FakeResponse(json.dumps(device).encode())
        if req.get_method() == "DELETE" and "/device/" in url:
            device_id = url.rsplit("/", 1)[-1]
            deleted.append(device_id)
            return FakeResponse(b"")
        raise AssertionError(f"unexpected request: {req.get_method()} {url}")

    return urlopen


def main() -> None:
    device = {"id": "nDeviceOwnedByTest11CNTRL", "hostname": "anemone-cert-1", "name": "anemone-cert-1.example.ts.net"}

    # Malformed device id is rejected before any network call.
    with mock.patch.object(module, "decrypt_common_secrets", side_effect=AssertionError("should not be called")):
        code, out, err = run_main(["--device-id", "not a valid id!", "--expect-hostname", "anemone-cert-1"])
        assert code != 0
        assert "unexpected shape" in err

    # Dry-run: reads the device, matches hostname, deletes nothing.
    deleted: list[str] = []
    with mock.patch.object(module, "decrypt_common_secrets", fake_secrets), mock.patch(
        "urllib.request.urlopen", make_urlopen(device, deleted)
    ):
        code, out, err = run_main(["--device-id", device["id"], "--expect-hostname", "anemone-cert-1"])
        assert code == 0, err
        assert "DRY RUN" in out
        assert deleted == []

    # Hostname mismatch refuses deletion even with --apply.
    deleted = []
    with mock.patch.object(module, "decrypt_common_secrets", fake_secrets), mock.patch(
        "urllib.request.urlopen", make_urlopen(device, deleted)
    ):
        code, out, err = run_main(["--device-id", device["id"], "--expect-hostname", "someone-else", "--apply"])
        assert code != 0
        assert "refusing to delete" in err
        assert deleted == []

    # Apply with matching hostname deletes exactly the requested stable ID.
    deleted = []
    with mock.patch.object(module, "decrypt_common_secrets", fake_secrets), mock.patch(
        "urllib.request.urlopen", make_urlopen(device, deleted)
    ):
        code, out, err = run_main(["--device-id", device["id"], "--expect-hostname", "anemone-cert-1", "--apply"])
        assert code == 0, err
        assert deleted == [device["id"]]
        assert "deleted device" in out

    # A device ID that does not exist is refused with a clear error, not silently ignored.
    deleted = []
    with mock.patch.object(module, "decrypt_common_secrets", fake_secrets), mock.patch(
        "urllib.request.urlopen", make_urlopen(device, deleted)
    ):
        code, out, err = run_main(["--device-id", "nMissingDeviceCNTRL", "--expect-hostname", "anemone-cert-1", "--apply"])
        assert code != 0
        assert "does not exist" in err
        assert deleted == []

    print("Tailscale device-delete safety tests passed")


if __name__ == "__main__":
    main()

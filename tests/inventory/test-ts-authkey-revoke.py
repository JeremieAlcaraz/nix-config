#!/usr/bin/env python3
"""Offline fixtures for the Tailscale disposable auth-key revocation wrapper."""
from __future__ import annotations

import importlib.util
import io
import json
import sys
import urllib.error
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/tailscale/ts-authkey-revoke.py"

spec = importlib.util.spec_from_file_location("ts_authkey_revoke", SCRIPT)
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
    sys.argv = ["ts-authkey-revoke.py"] + argv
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


def make_urlopen(known_id: str, deleted: list[str], respond_404_always=False):
    def urlopen(req, timeout=20):
        url = req.full_url
        if url.endswith("/oauth/token"):
            return FakeResponse(json.dumps({"access_token": "fake-token"}).encode())
        if req.get_method() == "DELETE" and "/keys/" in url:
            key_id = url.rsplit("/", 1)[-1]
            if respond_404_always or key_id != known_id:
                raise urllib.error.HTTPError(url, 404, "not found", {}, io.BytesIO(b"not found"))
            deleted.append(key_id)
            return FakeResponse(b"")
        raise AssertionError(f"unexpected request: {req.get_method()} {url}")

    return urlopen


def main() -> None:
    # Malformed key id is rejected before any network call.
    with mock.patch.object(module, "decrypt_common_secrets", side_effect=AssertionError("should not be called")):
        code, out, err = run_main(["--key-id", "not a valid id!"])
        assert code != 0
        assert "unexpected format" in err

    # Existing key is revoked by exact id.
    deleted: list[str] = []
    with mock.patch.object(module, "decrypt_common_secrets", fake_secrets), mock.patch(
        "urllib.request.urlopen", make_urlopen("kFakeKeyId11CNTRL", deleted)
    ):
        code, out, err = run_main(["--key-id", "kFakeKeyId11CNTRL"])
        assert code == 0, err
        assert deleted == ["kFakeKeyId11CNTRL"]
        assert "revoked auth key kFakeKeyId11CNTRL" in out

    # Already-consumed single-use key (404) is treated as success, not an error.
    deleted = []
    with mock.patch.object(module, "decrypt_common_secrets", fake_secrets), mock.patch(
        "urllib.request.urlopen", make_urlopen("kFakeKeyId11CNTRL", deleted, respond_404_always=True)
    ):
        code, out, err = run_main(["--key-id", "kFakeKeyId11CNTRL"])
        assert code == 0, err
        assert deleted == []

    print("Tailscale auth-key revoke safety tests passed")


if __name__ == "__main__":
    main()

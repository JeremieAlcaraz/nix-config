#!/usr/bin/env python3
"""Offline fixtures for the Tailscale disposable auth-key creation wrapper."""
from __future__ import annotations

import importlib.util
import io
import json
import sys
import tempfile
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/tailscale/ts-authkey-create.py"

spec = importlib.util.spec_from_file_location("ts_authkey_create", SCRIPT)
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
    sys.argv = ["ts-authkey-create.py"] + argv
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


def make_urlopen(created: list[dict], key_material="tskey-auth-fakevalue", expected_ephemeral=True):
    def urlopen(req, timeout=20):
        url = req.full_url
        if url.endswith("/oauth/token"):
            return FakeResponse(json.dumps({"access_token": "fake-token"}).encode())
        if req.get_method() == "POST" and url.endswith("/keys"):
            payload = json.loads(req.data.decode())
            created.append(payload)
            capabilities = payload["capabilities"]["devices"]["create"]
            assert capabilities["reusable"] is False
            assert capabilities["ephemeral"] is expected_ephemeral
            assert capabilities["preauthorized"] is True
            return FakeResponse(json.dumps({"id": "kFakeKeyId11CNTRL", "key": key_material}).encode())
        raise AssertionError(f"unexpected request: {req.get_method()} {url}")

    return urlopen


def main() -> None:
    with tempfile.TemporaryDirectory() as tmp:
        tmp_path = Path(tmp)
        key_file = tmp_path / "key"
        id_file = tmp_path / "id"

        # Out-of-range expiry is refused before any network call.
        with mock.patch.object(module, "decrypt_common_secrets", side_effect=AssertionError("should not be called")):
            code, out, err = run_main(
                ["--description", "certify:azalea:deadbeef", "--key-file", str(key_file), "--id-file", str(id_file), "--expiry-seconds", "30"]
            )
            assert code != 0
            assert "expiry" in err
            assert not key_file.exists()

        # Successful creation writes a 0600 key file and a matching id file, prints no secret.
        created: list[dict] = []
        with mock.patch.object(module, "decrypt_common_secrets", fake_secrets), mock.patch(
            "urllib.request.urlopen", make_urlopen(created)
        ):
            code, out, err = run_main(
                ["--description", "certify:azalea:deadbeef", "--key-file", str(key_file), "--id-file", str(id_file)]
            )
            assert code == 0, err
            assert key_file.read_text() == "tskey-auth-fakevalue"
            assert id_file.read_text() == "kFakeKeyId11CNTRL"
            assert oct(key_file.stat().st_mode)[-3:] == "600"
            assert "tskey-auth-fakevalue" not in out
            assert created[0]["capabilities"]["devices"]["create"]["tags"] == ["tag:newmachine"]
            assert created[0]["description"] == "certify:azalea:deadbeef"

        # A durable server uses a one-off, non-ephemeral key while retaining the same safe file contract.
        created = []
        with mock.patch.object(module, "decrypt_common_secrets", fake_secrets), mock.patch(
            "urllib.request.urlopen", make_urlopen(created, expected_ephemeral=False)
        ):
            code, out, err = run_main(
                [
                    "--description",
                    "provision-lavender",
                    "--key-file",
                    str(key_file),
                    "--id-file",
                    str(id_file),
                    "--persistent-device",
                ]
            )
            assert code == 0, err
            assert created[0]["capabilities"]["devices"]["create"]["ephemeral"] is False
            assert "persistent" in out
            assert "tskey-auth-fakevalue" not in out

        # A custom tag and expiry are forwarded exactly.
        created = []
        with mock.patch.object(module, "decrypt_common_secrets", fake_secrets), mock.patch(
            "urllib.request.urlopen", make_urlopen(created)
        ):
            code, out, err = run_main(
                [
                    "--description",
                    "certify:azalea:deadbeef",
                    "--key-file",
                    str(key_file),
                    "--id-file",
                    str(id_file),
                    "--tag",
                    "tag:custom",
                    "--expiry-seconds",
                    "600",
                ]
            )
            assert code == 0, err
            assert created[0]["capabilities"]["devices"]["create"]["tags"] == ["tag:custom"]
            assert created[0]["expirySeconds"] == 600

    print("Tailscale auth-key create safety tests passed")


if __name__ == "__main__":
    main()

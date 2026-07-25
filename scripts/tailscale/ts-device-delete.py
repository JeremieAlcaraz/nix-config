#!/usr/bin/env python3
"""Delete a single Tailscale device by its stable device ID, never by name.

This exists specifically for fleet certification cleanup (#627): a disposable
test clone may auto-join the tailnet, and cleanup must remove exactly that
device without ever matching or deleting a similarly named pre-existing node.
"""
import argparse
import json
import re
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SECRETS_FILE = ROOT / "secrets/common.yaml"


def fail(msg: str, code: int = 1):
    print(f"ERROR: {msg}", file=sys.stderr)
    sys.exit(code)


def decrypt_common_secrets() -> dict[str, str]:
    try:
        raw = subprocess.check_output(["sops", "-d", str(SECRETS_FILE)], text=True)
    except Exception as e:
        fail(f"cannot decrypt {SECRETS_FILE}: {e}")

    vals: dict[str, str] = {}
    for line in raw.splitlines():
        m = re.match(r'^([A-Za-z0-9_]+):\s*"?(.*?)"?\s*$', line)
        if m:
            vals[m.group(1)] = m.group(2)

    for key in ["tailscale_oauth_client_id", "tailscale_oauth_client_secret", "tailscale_tailnet"]:
        if not vals.get(key):
            fail(f"missing key in {SECRETS_FILE}: {key}")
    return vals


def oauth_token(client_id: str, client_secret: str) -> str:
    payload = urllib.parse.urlencode(
        {"client_id": client_id, "client_secret": client_secret, "grant_type": "client_credentials"}
    ).encode()
    req = urllib.request.Request(
        "https://api.tailscale.com/api/v2/oauth/token",
        data=payload,
        headers={"Content-Type": "application/x-www-form-urlencoded"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            resp = json.loads(r.read().decode())
    except Exception as e:
        fail(f"oauth token request failed: {e}")
    tok = resp.get("access_token", "")
    if not tok:
        fail("oauth response has no access_token")
    return tok


def get_device(token: str, device_id: str) -> dict:
    url = f"https://api.tailscale.com/api/v2/device/{urllib.parse.quote(device_id, safe='')}"
    req = urllib.request.Request(url, headers={"Authorization": f"Bearer {token}"}, method="GET")
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            return json.loads(r.read().decode())
    except urllib.error.HTTPError as e:
        if e.code == 404:
            fail(f"device {device_id} does not exist")
        msg = e.read().decode(errors="replace")
        fail(f"failed to read device {device_id} HTTP {e.code}: {msg[:280]}")
    except Exception as e:
        fail(f"failed to read device {device_id}: {e}")
    return {}


def delete_device(token: str, device_id: str):
    url = f"https://api.tailscale.com/api/v2/device/{urllib.parse.quote(device_id, safe='')}"
    req = urllib.request.Request(url, headers={"Authorization": f"Bearer {token}"}, method="DELETE")
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            r.read()
    except urllib.error.HTTPError as e:
        msg = e.read().decode(errors="replace")
        fail(f"failed to delete device {device_id} HTTP {e.code}: {msg[:280]}")
    except Exception as e:
        fail(f"failed to delete device {device_id}: {e}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device-id", required=True, help="Stable Tailscale device ID (never a hostname).")
    parser.add_argument("--expect-hostname", required=True, help="Hostname the device must currently report; refuses otherwise.")
    parser.add_argument("--apply", action="store_true", help="Actually delete. Without this flag the command is a dry-run.")
    args = parser.parse_args()

    if not re.fullmatch(r"[A-Za-z0-9_-]+", args.device_id):
        fail("device id has an unexpected shape; refusing")

    secrets = decrypt_common_secrets()
    token = oauth_token(secrets["tailscale_oauth_client_id"], secrets["tailscale_oauth_client_secret"])
    device = get_device(token, args.device_id)

    actual_hostname = str(device.get("hostname") or device.get("name", "").split(".")[0] or "")
    if actual_hostname != args.expect_hostname:
        fail(
            f"refusing to delete device {args.device_id}: hostname is {actual_hostname!r}, "
            f"expected {args.expect_hostname!r}"
        )

    print(f"device {args.device_id}: hostname={actual_hostname} name={device.get('name')} id={device.get('id')}")
    if not args.apply:
        print("DRY RUN: no Tailscale device was deleted. Pass --apply to delete.")
        return 0

    delete_device(token, args.device_id)
    print(f"deleted device {args.device_id} ({actual_hostname})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

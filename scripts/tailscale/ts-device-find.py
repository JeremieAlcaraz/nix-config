#!/usr/bin/env python3
"""Find a Tailscale device by exact hostname and print its stable ID.

Read-only. Fails closed if zero or more than one device matches, so callers
never guess which device to act on. Intended to be paired with
ts-device-delete.py, which requires an explicit device ID and re-verifies the
hostname before deleting anything.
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


def list_devices(token: str, tailnet: str) -> list[dict]:
    url = f"https://api.tailscale.com/api/v2/tailnet/{urllib.parse.quote(tailnet, safe='')}/devices"
    req = urllib.request.Request(url, headers={"Authorization": f"Bearer {token}"}, method="GET")
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            return json.loads(r.read().decode()).get("devices", [])
    except urllib.error.HTTPError as e:
        msg = e.read().decode(errors="replace")
        fail(f"failed to list devices HTTP {e.code}: {msg[:280]}")
    except Exception as e:
        fail(f"failed to list devices: {e}")
    return []


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--hostname", required=True, help="Exact device hostname to find.")
    parser.add_argument("--allow-zero", action="store_true", help="Exit 0 with no output if the device is absent instead of failing.")
    args = parser.parse_args()

    secrets = decrypt_common_secrets()
    token = oauth_token(secrets["tailscale_oauth_client_id"], secrets["tailscale_oauth_client_secret"])
    devices = list_devices(token, secrets["tailscale_tailnet"])

    matches = [d for d in devices if str(d.get("hostname", "")) == args.hostname]
    if not matches:
        if args.allow_zero:
            return 0
        fail(f"no device found with hostname {args.hostname!r}")
    if len(matches) > 1:
        ids = ", ".join(str(d.get("id")) for d in matches)
        fail(f"refusing to pick: {len(matches)} devices share hostname {args.hostname!r} (ids: {ids})")

    device = matches[0]
    print(json.dumps({"id": device.get("id"), "hostname": device.get("hostname"), "name": device.get("name")}))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

#!/usr/bin/env python3
"""Create a short-lived, single-use Tailscale auth key for one disposable join.

Used only by certification adapters that create a brand-new CT from an OS
template (no pre-authenticated clone template exists). The key is:

- ephemeral: the resulting device is auto-removed by Tailscale once offline;
- single-use (reusable=false): it cannot join a second device;
- preauthorized: no manual approval step is required;
- tagged tag:newmachine: matches the fleet's existing auto-approve policy;
- short-lived: default 1 hour expiry, never printed to a log, written only
  to a caller-supplied file with mode 0600.

Pairs with ts-authkey-revoke.py, which deletes the key by its stable ID
after use so an unused/expired key never lingers in the tailnet.
"""
import argparse
import json
import os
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


def create_key(token: str, tailnet: str, tag: str, expiry_seconds: int, description: str) -> dict:
    url = f"https://api.tailscale.com/api/v2/tailnet/{urllib.parse.quote(tailnet, safe='')}/keys"
    payload = {
        "capabilities": {
            "devices": {
                "create": {
                    "reusable": False,
                    "ephemeral": True,
                    "preauthorized": True,
                    "tags": [tag],
                }
            }
        },
        "expirySeconds": expiry_seconds,
        "description": description,
    }
    req = urllib.request.Request(
        url,
        data=json.dumps(payload).encode(),
        headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            return json.loads(r.read().decode())
    except urllib.error.HTTPError as e:
        msg = e.read().decode(errors="replace")
        fail(f"failed to create auth key HTTP {e.code}: {msg[:280]}")
    except Exception as e:
        fail(f"failed to create auth key: {e}")
    return {}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tag", default="tag:newmachine", help="Single tag to preauthorize (default: tag:newmachine).")
    parser.add_argument("--expiry-seconds", type=int, default=3600, help="Key lifetime in seconds (default: 3600).")
    parser.add_argument("--description", required=True, help="Human-readable description stored on the key, e.g. certify:azalea:<hash>.")
    parser.add_argument("--key-file", required=True, type=Path, help="Destination file for the raw key material, written with mode 0600.")
    parser.add_argument("--id-file", required=True, type=Path, help="Destination file for the key's stable ID (for later revocation).")
    args = parser.parse_args()

    if args.expiry_seconds < 60 or args.expiry_seconds > 24 * 3600:
        fail("--expiry-seconds must be between 60 and 86400 for a disposable certification key")

    secrets = decrypt_common_secrets()
    token = oauth_token(secrets["tailscale_oauth_client_id"], secrets["tailscale_oauth_client_secret"])
    key = create_key(token, secrets["tailscale_tailnet"], args.tag, args.expiry_seconds, args.description)

    key_id = key.get("id")
    key_material = key.get("key")
    if not key_id or not key_material:
        fail("auth key response missing id or key material")

    args.key_file.parent.mkdir(parents=True, exist_ok=True)
    fd = os.open(args.key_file, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as handle:
        handle.write(key_material)
    args.id_file.write_text(key_id)
    print(f"created single-use ephemeral auth key {key_id} (expires in {args.expiry_seconds}s, tag {args.tag})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

#!/usr/bin/env python3
"""Revoke a Tailscale auth key by its stable ID.

Pairs with ts-authkey-create.py. Deletes only by exact key ID, never by
description or guess, so a caller can never accidentally revoke an unrelated
key. Safe to call on an already-consumed single-use key: Tailscale returns
404 in that case, which this tool treats as success (nothing left to leak).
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


def revoke_key(token: str, tailnet: str, key_id: str) -> None:
    url = f"https://api.tailscale.com/api/v2/tailnet/{urllib.parse.quote(tailnet, safe='')}/keys/{urllib.parse.quote(key_id, safe='')}"
    req = urllib.request.Request(url, headers={"Authorization": f"Bearer {token}"}, method="DELETE")
    try:
        with urllib.request.urlopen(req, timeout=20):
            pass
    except urllib.error.HTTPError as e:
        if e.code == 404:
            return
        msg = e.read().decode(errors="replace")
        fail(f"failed to revoke auth key {key_id} HTTP {e.code}: {msg[:280]}")
    except Exception as e:
        fail(f"failed to revoke auth key {key_id}: {e}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--key-id", required=True, help="Stable key ID to revoke, as returned by ts-authkey-create.py.")
    args = parser.parse_args()

    if not re.fullmatch(r"[A-Za-z0-9]+", args.key_id):
        fail("--key-id has an unexpected format")

    secrets = decrypt_common_secrets()
    token = oauth_token(secrets["tailscale_oauth_client_id"], secrets["tailscale_oauth_client_secret"])
    revoke_key(token, secrets["tailscale_tailnet"], args.key_id)
    print(f"revoked auth key {args.key_id}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

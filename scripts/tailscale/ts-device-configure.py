#!/usr/bin/env python3
"""Configure one existing Tailscale device through the repository OAuth client.

The command resolves the device by stable ID, verifies its exact hostname, then
optionally replaces its full tag set and disables key expiry. It is dry-run by
default and never prints OAuth credentials or auth keys.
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


def fail(message: str, code: int = 1) -> None:
    print(f"ERROR: {message}", file=sys.stderr)
    raise SystemExit(code)


def decrypt_common_secrets() -> dict[str, str]:
    try:
        raw = subprocess.check_output(["sops", "-d", str(SECRETS_FILE)], text=True)
    except Exception as exc:
        fail(f"cannot decrypt {SECRETS_FILE}: {exc}")

    values: dict[str, str] = {}
    for line in raw.splitlines():
        match = re.match(r'^([A-Za-z0-9_]+):\s*"?(.*?)"?\s*$', line)
        if match:
            values[match.group(1)] = match.group(2)

    for key in ["tailscale_oauth_client_id", "tailscale_oauth_client_secret"]:
        if not values.get(key):
            fail(f"missing key in {SECRETS_FILE}: {key}")
    return values


def oauth_token(client_id: str, client_secret: str) -> str:
    payload = urllib.parse.urlencode(
        {"client_id": client_id, "client_secret": client_secret, "grant_type": "client_credentials"}
    ).encode()
    request = urllib.request.Request(
        "https://api.tailscale.com/api/v2/oauth/token",
        data=payload,
        headers={"Content-Type": "application/x-www-form-urlencoded"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(request, timeout=20) as response:
            token = json.loads(response.read().decode()).get("access_token", "")
    except Exception as exc:
        fail(f"OAuth token request failed: {exc}")
    if not token:
        fail("OAuth response has no access_token")
    return token


def api_request(token: str, method: str, path: str, payload: dict | None = None) -> dict:
    body = json.dumps(payload).encode() if payload is not None else None
    request = urllib.request.Request(
        f"https://api.tailscale.com/api/v2{path}",
        data=body,
        headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"},
        method=method,
    )
    try:
        with urllib.request.urlopen(request, timeout=20) as response:
            raw = response.read()
            return json.loads(raw.decode()) if raw else {}
    except urllib.error.HTTPError as exc:
        detail = exc.read().decode(errors="replace")
        fail(f"Tailscale API {method} {path} failed HTTP {exc.code}: {detail[:400]}")
    except Exception as exc:
        fail(f"Tailscale API {method} {path} failed: {exc}")
    return {}


def device_hostname(device: dict) -> str:
    return str(device.get("hostname") or str(device.get("name", "")).split(".")[0])


def normalized_tags(device: dict) -> list[str]:
    return sorted(str(tag) for tag in (device.get("tags") or []))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device-id", required=True, help="Stable Tailscale device ID; never a hostname.")
    parser.add_argument("--expect-hostname", required=True, help="Exact hostname required before any mutation.")
    parser.add_argument("--name", help="Desired canonical Tailscale machine name.")
    parser.add_argument("--tag", action="append", required=True, help="Desired complete tag set; repeat for multiple tags.")
    parser.add_argument("--disable-key-expiry", action="store_true", help="Disable key expiry after applying tags.")
    parser.add_argument("--apply", action="store_true", help="Apply changes. Without this flag the command is read-only.")
    args = parser.parse_args()

    if not re.fullmatch(r"[A-Za-z0-9_-]+", args.device_id):
        fail("device ID has an unexpected shape; refusing")
    tags = sorted(set(args.tag))
    if any(not re.fullmatch(r"tag:[a-z0-9][a-z0-9-]*", tag) for tag in tags):
        fail("every tag must match tag:<lowercase-name>")

    secrets = decrypt_common_secrets()
    token = oauth_token(secrets["tailscale_oauth_client_id"], secrets["tailscale_oauth_client_secret"])
    device_path = f"/device/{urllib.parse.quote(args.device_id, safe='')}"
    before = api_request(token, "GET", device_path)
    actual_hostname = device_hostname(before)
    if actual_hostname != args.expect_hostname:
        fail(
            f"refusing to configure device {args.device_id}: hostname is {actual_hostname!r}, "
            f"expected {args.expect_hostname!r}"
        )

    print(
        json.dumps(
            {
                "device_id": args.device_id,
                "hostname": actual_hostname,
                "before_name": before.get("name"),
                "before_tags": normalized_tags(before),
                "before_key_expiry_disabled": before.get("keyExpiryDisabled"),
                "desired_name": args.name,
                "desired_tags": tags,
                "disable_key_expiry": args.disable_key_expiry,
                "mode": "apply" if args.apply else "dry-run",
            },
            indent=2,
            sort_keys=True,
        )
    )
    if not args.apply:
        print("DRY RUN: no Tailscale device setting was changed. Pass --apply to continue.")
        return 0

    if args.name:
        api_request(token, "POST", f"{device_path}/name", {"name": args.name})
    api_request(token, "POST", f"{device_path}/tags", {"tags": tags})
    if args.disable_key_expiry:
        api_request(token, "POST", f"{device_path}/key", {"keyExpiryDisabled": True})

    after = api_request(token, "GET", device_path)
    after_tags = normalized_tags(after)
    if args.name and str(after.get("name", "")).split(".")[0] != args.name:
        fail(f"postcondition failed: name is {after.get('name')!r}, expected prefix {args.name!r}")
    if after_tags != tags:
        fail(f"postcondition failed: tags are {after_tags!r}, expected {tags!r}")
    if args.disable_key_expiry and after.get("keyExpiryDisabled") is not True:
        fail("postcondition failed: key expiry is not disabled")

    print(
        json.dumps(
            {
                "device_id": args.device_id,
                "hostname": device_hostname(after),
                "name": after.get("name"),
                "tags": after_tags,
                "key_expiry_disabled": after.get("keyExpiryDisabled"),
                "result": "configured",
            },
            indent=2,
            sort_keys=True,
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

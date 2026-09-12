#!/usr/bin/env python3
import argparse
import importlib.util
import json
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SERVICES_FILE = ROOT / "ops/tailscale/services.json"
AUTH_SCRIPT = ROOT / "scripts/tailscale/ts-service-ensure.py"


def fail(message: str):
    print(f"ERROR: {message}", file=sys.stderr)
    raise SystemExit(1)


def load_auth():
    spec = importlib.util.spec_from_file_location("ts_service_ensure", AUTH_SCRIPT)
    if spec is None or spec.loader is None:
        fail(f"cannot load {AUTH_SCRIPT}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def request_json(url: str, token: str, method: str = "GET"):
    request = urllib.request.Request(url, headers={"Authorization": f"Bearer {token}"}, method=method)
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            raw = response.read().decode()
            return response.status, json.loads(raw) if raw else None
    except urllib.error.HTTPError as error:
        if error.code == 404:
            return 404, None
        detail = error.read().decode(errors="replace")
        fail(f"Tailscale API {method} failed HTTP {error.code}: {detail[:280]}")
    except Exception as error:
        fail(f"Tailscale API {method} failed: {error}")


def require_tombstone(service: str):
    config = json.loads(SERVICES_FILE.read_text())
    active = {entry.get("name") for entry in config.get("services", []) if isinstance(entry, dict)}
    removed = set(config.get("removedServices", []))
    if service in active:
        fail(f"{service} is still active in {SERVICES_FILE}")
    if service not in removed:
        fail(f"{service} has no removedServices tombstone in {SERVICES_FILE}")


def main():
    parser = argparse.ArgumentParser(description="Delete one tombstoned, unadvertised Tailscale Service VIP")
    parser.add_argument("service", help="service name with or without svc: prefix")
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--confirm", default="")
    args = parser.parse_args()

    service = args.service.removeprefix("svc:")
    svc = f"svc:{service}"
    require_tombstone(service)

    auth = load_auth()
    secrets = auth.load_secrets()
    token = auth.oauth_token(secrets["tailscale_oauth_client_id"], secrets["tailscale_oauth_client_secret"])
    encoded_tailnet = urllib.parse.quote(secrets["tailscale_tailnet"], safe="")
    encoded_service = urllib.parse.quote(svc, safe=":")
    base = f"https://api.tailscale.com/api/v2/tailnet/{encoded_tailnet}/services/{encoded_service}"

    status, definition = request_json(base, token)
    if status == 404:
        print(f"Service {svc} is already absent.")
        return

    _, devices = request_json(f"{base}/devices", token)
    if devices not in ({}, [], None):
        fail(f"{svc} still has advertising devices; drain them before deleting the VIP")

    print(f"Tombstoned service: {svc}")
    print(f"- ports: {', '.join(definition.get('ports', []))}")
    print("- advertising devices: none")
    if not args.apply:
        print(f"Dry-run only. Apply with --confirm REMOVE-TAILSCALE-SERVICE:{service}")
        return

    expected = f"REMOVE-TAILSCALE-SERVICE:{service}"
    if args.confirm != expected:
        fail(f"apply requires --confirm {expected}")
    request_json(base, token, method="DELETE")
    verified, _ = request_json(base, token)
    if verified != 404:
        fail(f"post-delete verification failed for {svc}")
    print(f"Deleted {svc}; post-delete 404 verified.")


if __name__ == "__main__":
    main()

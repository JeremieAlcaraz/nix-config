#!/usr/bin/env python3
"""Idempotently ensure one DNS-only Cloudflare record without logging credentials."""

from __future__ import annotations

import argparse
import ipaddress
import json
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

DEFAULT_API_BASE = "https://api.cloudflare.com/client/v4"
MANAGED_COMMENT = "Managed by infra: private J12Z Surrealist studio"


class CloudflareError(RuntimeError):
    pass


def read_required(path: Path, label: str) -> str:
    try:
        value = path.read_text(encoding="utf-8").strip()
    except OSError as error:
        raise CloudflareError(f"cannot read {label} file {path}: {error}") from error
    if not value:
        raise CloudflareError(f"{label} file is empty: {path}")
    return value


def api_request(
    *,
    method: str,
    url: str,
    token: str,
    payload: dict[str, Any] | None = None,
) -> dict[str, Any]:
    body = None if payload is None else json.dumps(payload).encode("utf-8")
    request = urllib.request.Request(
        url,
        data=body,
        method=method,
        headers={
            "Authorization": f"Bearer {token}",
            "Content-Type": "application/json",
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            result = json.loads(response.read().decode("utf-8"))
    except urllib.error.HTTPError as error:
        detail = error.read().decode("utf-8", errors="replace")[:500]
        raise CloudflareError(f"Cloudflare API HTTP {error.code}: {detail}") from error
    except (OSError, json.JSONDecodeError) as error:
        raise CloudflareError(f"Cloudflare API request failed: {error}") from error

    if not isinstance(result, dict) or result.get("success") is not True:
        raise CloudflareError(
            f"Cloudflare API rejected request: {json.dumps(result.get('errors', []))}"
        )
    return result


def resolve_zone_id(*, api_base: str, token: str, zone_name: str) -> str:
    zones_url = f"{api_base.rstrip('/')}/zones?{urllib.parse.urlencode({'name': zone_name, 'status': 'active'})}"
    response = api_request(method="GET", url=zones_url, token=token)
    zones = response.get("result", [])
    if not isinstance(zones, list) or len(zones) != 1:
        raise CloudflareError(
            f"expected exactly one active Cloudflare zone named {zone_name}, found {len(zones) if isinstance(zones, list) else 'invalid result'}"
        )
    zone_id = zones[0].get("id") if isinstance(zones[0], dict) else None
    if not isinstance(zone_id, str) or not zone_id:
        raise CloudflareError(f"Cloudflare zone {zone_name} has no id")
    return zone_id


def desired_record(name: str, content: str) -> dict[str, Any]:
    try:
        address = ipaddress.ip_address(content)
        record_type = "A" if address.version == 4 else "AAAA"
    except ValueError:
        record_type = "CNAME"
    return {
        "type": record_type,
        "name": name,
        "content": content,
        "ttl": 1,
        "proxied": False,
        "comment": MANAGED_COMMENT,
    }


def record_matches(record: dict[str, Any], desired: dict[str, Any]) -> bool:
    return all(record.get(key) == value for key, value in desired.items())


def ensure_record(
    *,
    api_base: str,
    zone_id: str,
    token: str,
    name: str,
    content: str,
) -> str:
    records_url = f"{api_base.rstrip('/')}/zones/{urllib.parse.quote(zone_id, safe='')}/dns_records"
    query = urllib.parse.urlencode({"name": name})
    listed = api_request(method="GET", url=f"{records_url}?{query}", token=token)
    records = listed.get("result", [])
    if not isinstance(records, list):
        raise CloudflareError("Cloudflare API returned an invalid DNS record list")
    if len(records) > 1:
        raise CloudflareError(f"multiple DNS records already exist for {name}")
    desired = desired_record(name, content)
    if records and records[0].get("type") != desired["type"]:
        current = records[0]
        owned_legacy_cname = (
            current.get("type") == "CNAME"
            and current.get("comment") == MANAGED_COMMENT
            and current.get("content", "").rstrip(".") == "host.tailnet.example"
            and name == "surrealist.jeremiealcaraz.com"
            and desired["type"] == "A"
        )
        if not owned_legacy_cname:
            raise CloudflareError(
                f"refusing to replace existing {current.get('type', 'unknown')} record for {name}"
            )

    if not records:
        api_request(method="POST", url=records_url, token=token, payload=desired)
        return "created"

    current = records[0]
    if not isinstance(current, dict) or not isinstance(current.get("id"), str):
        raise CloudflareError("Cloudflare API returned a DNS record without an id")
    if record_matches(current, desired):
        return "unchanged"

    record_url = f"{records_url}/{urllib.parse.quote(current['id'], safe='')}"
    api_request(method="PUT", url=record_url, token=token, payload=desired)
    return "updated"


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    zone = parser.add_mutually_exclusive_group(required=True)
    zone.add_argument("--zone-id-file", type=Path)
    zone.add_argument("--zone-name")
    parser.add_argument("--token-file", required=True, type=Path)
    parser.add_argument("--name", required=True)
    parser.add_argument("--content", required=True)
    parser.add_argument("--api-base", default=DEFAULT_API_BASE)
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    try:
        token = read_required(args.token_file, "API token")
        zone_id = (
            read_required(args.zone_id_file, "zone id")
            if args.zone_id_file
            else resolve_zone_id(
                api_base=args.api_base,
                token=token,
                zone_name=args.zone_name.rstrip("."),
            )
        )
        result = ensure_record(
            api_base=args.api_base,
            zone_id=zone_id,
            token=token,
            name=args.name.rstrip("."),
            content=args.content.rstrip("."),
        )
    except CloudflareError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 1

    print(f"Cloudflare DNS record {args.name}: {result}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

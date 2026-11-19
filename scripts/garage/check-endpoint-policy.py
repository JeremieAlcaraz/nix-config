#!/usr/bin/env python3
"""Validate the declared Garage endpoint policy without network access."""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
POLICY = ROOT / "docs/reference/garage-endpoint-policy.md"
SERVICES = ROOT / "ops/tailscale/services.json"
GATEWAY = ROOT / "hosts/hawthorn/services/public-gateway/gateway.nix"
BRAND_ENV = ROOT / "hosts/peony/services/brand/.env.template"
LINKED_DOCS = (
    ROOT / "hosts/lotus/services/garage/README.md",
    ROOT / "hosts/hawthorn/README.md",
    ROOT / "hosts/peony/services/brand/README.md",
)

EXPECTED_TAILNET_SERVICES = {
    "s3": ("root@lotus", 3900),
    "brand-assets": ("root@lotus", 3902),
    "j12z-assets": ("root@lotus", 3902),
}

EXPECTED_ENDPOINTS = {
    "https://host.tailnet.example",
    "https://host.tailnet.example",
    "https://host.tailnet.example",
    "https://assets.jeremiealcaraz.com",
    "https://brand.jeremiealcaraz.com",
}


def fail(message: str) -> None:
    print(f"[FAIL] {message}", file=sys.stderr)
    raise SystemExit(1)


def read(path: Path) -> str:
    if not path.is_file():
        fail(f"missing required file: {path.relative_to(ROOT)}")
    return path.read_text(encoding="utf-8")


def validate_services() -> None:
    payload = json.loads(read(SERVICES))
    services = payload.get("services")
    if not isinstance(services, list):
        fail("ops/tailscale/services.json must contain a services array")

    by_name = {service.get("name"): service for service in services}
    for name, (host, port) in EXPECTED_TAILNET_SERVICES.items():
        service = by_name.get(name)
        if service is None:
            fail(f"missing declared Tailscale service: {name}")
        if service.get("host") != host or service.get("port") != port:
            fail(
                f"service {name} must target {host}:{port}; got "
                f"{service.get('host')}:{service.get('port')}"
            )

    garage_services = {
        service.get("name")
        for service in services
        if service.get("host") == "root@lotus" and service.get("port") in {3900, 3902}
    }
    unexpected = garage_services - EXPECTED_TAILNET_SERVICES.keys()
    if unexpected:
        fail(
            "new Lotus Garage endpoint services require a policy update: "
            + ", ".join(sorted(unexpected))
        )
    print("[OK] Garage Tailscale services match the endpoint policy")


def validate_policy() -> None:
    text = read(POLICY)
    for endpoint in sorted(EXPECTED_ENDPOINTS):
        if endpoint not in text:
            fail(f"policy does not document {endpoint}")

    required_phrases = (
        "API S3 authentifiée",
        "Website J12Z dans le tailnet",
        "Origine publique J12Z",
        "Website Brand dans le tailnet",
        "https://brand.jeremiealcaraz.com/images/<id>.<format>",
        "Ne pas créer",
        "host.tailnet.example/<bucket>/<object-key>",
    )
    for phrase in required_phrases:
        if phrase not in text:
            fail(f"policy is missing required decision text: {phrase}")

    table_endpoints = set(
        re.findall(r"^\| `(https://[^`]+)` \|", text, flags=re.MULTILINE)
    )
    if table_endpoints != EXPECTED_ENDPOINTS:
        fail(
            "canonical policy matrix endpoint mismatch: expected "
            f"{sorted(EXPECTED_ENDPOINTS)}, got {sorted(table_endpoints)}"
        )
    print("[OK] canonical Garage endpoint matrix is complete")


def validate_public_j12z_route() -> None:
    gateway = read(GATEWAY)
    if 'virtualHosts."http://assets.jeremiealcaraz.com"' not in gateway:
        fail("Hawthorn does not declare assets.jeremiealcaraz.com")
    if "header_up Host host.tailnet.example" not in gateway:
        fail("Hawthorn must preserve the J12Z Garage website Host selector")
    print("[OK] public J12Z route preserves the internal bucket selector")


def validate_brand_contract() -> None:
    env_template = read(BRAND_ENV)
    expected = {
        "BRAND_STORAGE_ENDPOINT": "https://host.tailnet.example",
        "BRAND_STORAGE_PUBLIC_ENDPOINT": "https://host.tailnet.example",
    }
    for key, value in expected.items():
        if f"{key}={value}" not in env_template:
            fail(f"Brand template must keep {key} on the authenticated tailnet S3 API")
    print("[OK] Brand signed links remain on the authenticated tailnet S3 API")


def validate_doc_links() -> None:
    policy_ref = "docs/reference/garage-endpoint-policy.md"
    for path in LINKED_DOCS:
        if policy_ref not in read(path):
            fail(f"{path.relative_to(ROOT)} must link to {policy_ref}")
    print("[OK] Garage, Hawthorn, and Brand docs link to the canonical policy")


def main() -> None:
    validate_services()
    validate_policy()
    validate_public_j12z_route()
    validate_brand_contract()
    validate_doc_links()
    print("[OK] Garage endpoint policy validation passed")


if __name__ == "__main__":
    main()

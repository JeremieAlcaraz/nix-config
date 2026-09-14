#!/usr/bin/env python3
"""Validate MimiRemind consumer manifests and render the runtime registry."""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any

API_VERSION = "infra.jeremiealcaraz.com/mimiremind-consumer/v1"
SECRET_KEY_PATTERN = re.compile(r"(?:^|_)(?:api_?key|credential|password|private_?key|secret|token)(?:$|_)", re.I)


class ManifestError(ValueError):
    pass


def load_yaml(path: Path) -> dict[str, Any]:
    try:
        result = subprocess.run(
            ["yq", "-o=json", str(path)],
            check=True,
            capture_output=True,
            text=True,
        )
    except FileNotFoundError as exc:
        raise ManifestError("required command yq is unavailable") from exc
    except subprocess.CalledProcessError as exc:
        detail = exc.stderr.strip() or "invalid YAML"
        raise ManifestError(f"{path}: {detail}") from exc
    try:
        value = json.loads(result.stdout)
    except json.JSONDecodeError as exc:
        raise ManifestError(f"{path}: yq returned invalid JSON") from exc
    if not isinstance(value, dict):
        raise ManifestError(f"{path}: manifest must be an object")
    return value


def require_string(path: Path, manifest: dict[str, Any], field: str, *, minimum: int = 1, maximum: int | None = None) -> str:
    value = manifest.get(field)
    if not isinstance(value, str) or len(value) < minimum or (maximum is not None and len(value) > maximum):
        raise ManifestError(f"{path}: {field} must be a string between {minimum} and {maximum or 'unbounded'} characters")
    return value


def validate_manifest(path: Path, manifest: dict[str, Any], schema: dict[str, Any]) -> None:
    required = set(schema["required"])
    allowed = set(schema["properties"])
    missing = sorted(required - set(manifest))
    unknown = sorted(set(manifest) - allowed)
    if missing:
        raise ManifestError(f"{path}: missing required fields: {', '.join(missing)}")
    if unknown:
        raise ManifestError(f"{path}: unknown fields: {', '.join(unknown)}")
    for key in manifest:
        if SECRET_KEY_PATTERN.search(key):
            raise ManifestError(f"{path}: secret-like field is forbidden: {key}")

    if manifest["api_version"] != API_VERSION:
        raise ManifestError(f"{path}: unsupported api_version {manifest['api_version']!r}")

    consumer_id = require_string(path, manifest, "id", minimum=2, maximum=64)
    host = require_string(path, manifest, "host")
    require_string(path, manifest, "display_name", maximum=80)
    identifier_pattern = re.compile(schema["properties"]["id"]["pattern"])
    host_pattern = re.compile(schema["properties"]["host"]["pattern"])
    if not identifier_pattern.fullmatch(consumer_id):
        raise ManifestError(f"{path}: invalid consumer id {consumer_id!r}")
    if not host_pattern.fullmatch(host):
        raise ManifestError(f"{path}: invalid host {host!r}")
    if consumer_id == host:
        raise ManifestError(f"{path}: consumer id must be stable service identity, not host name {host!r}")

    for field in ("kind", "environment", "sdk"):
        value = manifest[field]
        allowed_values = schema["properties"][field]["enum"]
        if value not in allowed_values:
            raise ManifestError(f"{path}: invalid {field} {value!r}; expected one of {', '.join(allowed_values)}")

    scopes = manifest["scopes"]
    allowed_scopes = set(schema["properties"]["scopes"]["items"]["enum"])
    if not isinstance(scopes, list) or not scopes or not all(isinstance(scope, str) for scope in scopes):
        raise ManifestError(f"{path}: scopes must be a non-empty string array")
    if len(scopes) != len(set(scopes)):
        raise ManifestError(f"{path}: duplicate scopes are forbidden")
    unknown_scopes = sorted(set(scopes) - allowed_scopes)
    if unknown_scopes:
        raise ManifestError(f"{path}: unknown scopes: {', '.join(unknown_scopes)}")


def known_hosts(root: Path) -> set[str]:
    hosts: set[str] = set()
    for path in sorted((root / "hosts").glob("*/inventory.yaml")):
        inventory = load_yaml(path)
        metadata = inventory.get("metadata")
        if inventory.get("api_version") != "infra.jeremiealcaraz.com/v1" or not isinstance(metadata, dict):
            continue
        name = metadata.get("name")
        if isinstance(name, str) and metadata.get("lifecycle") == "active":
            hosts.add(name)
    return hosts


def load_manifests(root: Path, manifests_dir: Path, schema_path: Path) -> list[dict[str, Any]]:
    try:
        schema = json.loads(schema_path.read_text())
    except (OSError, json.JSONDecodeError) as exc:
        raise ManifestError(f"cannot load schema {schema_path}: {exc}") from exc
    if schema.get("properties", {}).get("api_version", {}).get("const") != API_VERSION:
        raise ManifestError(f"{schema_path}: schema api_version does not match generator")

    paths = sorted(manifests_dir.glob("*.yaml"))
    if not paths:
        raise ManifestError(f"{manifests_dir}: no consumer manifests found")
    hosts = known_hosts(root)
    manifests: list[dict[str, Any]] = []
    ids: dict[str, Path] = {}
    for path in paths:
        manifest = load_yaml(path)
        validate_manifest(path, manifest, schema)
        consumer_id = manifest["id"]
        if consumer_id in ids:
            raise ManifestError(f"{path}: duplicate consumer id {consumer_id!r}; first declared in {ids[consumer_id]}")
        if manifest["host"] not in hosts:
            raise ManifestError(f"{path}: host {manifest['host']!r} is not a known active v1 host")
        ids[consumer_id] = path
        manifests.append(manifest)
    return sorted(manifests, key=lambda item: item["id"])


def render_registry(manifests: list[dict[str, Any]]) -> bytes:
    registry = {
        "version": 1,
        "consumers": [
            {
                "id": manifest["id"],
                "display_name": manifest["display_name"],
                "kind": manifest["kind"],
                "environment": manifest["environment"],
                "host": manifest["host"],
            }
            for manifest in manifests
        ],
    }
    return (json.dumps(registry, indent=2, ensure_ascii=False) + "\n").encode()


def atomic_write(path: Path, payload: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(payload)
            handle.flush()
            os.fsync(handle.fileno())
        os.chmod(temporary, 0o644)
        os.replace(temporary, path)
    finally:
        try:
            os.unlink(temporary)
        except FileNotFoundError:
            pass


def parse_args() -> argparse.Namespace:
    default_root = Path(__file__).resolve().parents[2]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("validate", "render", "check"))
    parser.add_argument("--root", type=Path, default=default_root)
    parser.add_argument("--manifests-dir", type=Path)
    parser.add_argument("--schema", type=Path)
    parser.add_argument("--output", type=Path)
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    root = args.root.resolve()
    manifests_dir = (args.manifests_dir or root / "ops/mimiremind/consumers/manifests").resolve()
    schema = (args.schema or root / "ops/mimiremind/consumers/v1.schema.json").resolve()
    output = (args.output or root / "ops/mimiremind/generated/consumers.json").resolve()
    try:
        manifests = load_manifests(root, manifests_dir, schema)
        payload = render_registry(manifests)
        if args.command == "validate":
            print(f"validated {len(manifests)} MimiRemind consumer manifests")
        elif args.command == "render":
            atomic_write(output, payload)
            print(f"rendered {len(manifests)} consumers to {output}")
        else:
            try:
                current = output.read_bytes()
            except FileNotFoundError as exc:
                raise ManifestError(f"generated registry missing: {output}; run render") from exc
            if current != payload:
                raise ManifestError(f"generated registry is stale: {output}; run render")
            print(f"MimiRemind consumer registry is current ({len(manifests)} consumers)")
    except ManifestError as exc:
        print(f"consumer registry error: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

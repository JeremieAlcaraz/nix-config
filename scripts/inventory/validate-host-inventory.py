#!/usr/bin/env python3
"""Validate v1 host inventories and repository-local relationships without mutation."""

from __future__ import annotations

import argparse
import json
import re
import shutil
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Iterable

API_VERSION = "infra.jeremiealcaraz.com/v1"
FORBIDDEN_SECRET_KEYS = {
    "api_key",
    "auth_key",
    "client_secret",
    "password",
    "private_key",
    "secret_value",
    "token",
}


@dataclass(frozen=True)
class Finding:
    level: str
    code: str
    path: str
    message: str


@dataclass
class Inventory:
    path: Path
    data: dict[str, Any]
    schema_valid: bool = False

    @property
    def name(self) -> str:
        return str(self.data.get("metadata", {}).get("name", ""))

    @property
    def kind(self) -> str:
        return str(self.data.get("kind", ""))


class Validator:
    def __init__(self, root: Path, schema: Path, strict: bool) -> None:
        self.root = root.resolve()
        self.schema = schema.resolve()
        self.strict = strict
        self.findings: list[Finding] = []
        self.inventories: list[Inventory] = []
        self.declared_host_dirs: set[str] = set()
        self.just_targets = self._load_just_targets()

    def relative(self, path: Path) -> str:
        try:
            return str(path.resolve().relative_to(self.root))
        except ValueError:
            return str(path)

    def add(self, level: str, code: str, path: Path | str, message: str) -> None:
        display = self.relative(path) if isinstance(path, Path) else path
        self.findings.append(Finding(level, code, display, message))

    def run(self) -> int:
        self._discover()
        valid = [inventory for inventory in self.inventories if inventory.schema_valid]
        self._validate_cross_file(valid)

        for inventory in valid:
            if not any(
                finding.level == "FAIL" and finding.path == self.relative(inventory.path)
                for finding in self.findings
            ):
                self.add("OK", "V1_VALID", inventory.path, "v1 inventory is valid")

        level_order = {"FAIL": 0, "WARN": 1, "OK": 2}
        for finding in sorted(
            self.findings,
            key=lambda item: (level_order[item.level], item.path, item.code, item.message),
        ):
            print(f"{finding.level:<4} {finding.code:<28} {finding.path}: {finding.message}")

        counts = {
            level: sum(finding.level == level for finding in self.findings)
            for level in ("OK", "WARN", "FAIL")
        }
        print(
            "SUMMARY "
            f"v1={len(valid)} legacy={sum(i.data.get('api_version') != API_VERSION for i in self.inventories)} "
            f"ok={counts['OK']} warn={counts['WARN']} fail={counts['FAIL']}"
        )
        return 1 if counts["FAIL"] else 0

    def _discover(self) -> None:
        hosts_root = self.root / "hosts"
        if not hosts_root.is_dir():
            self.add("FAIL", "HOSTS_ROOT_MISSING", hosts_root, "hosts directory does not exist")
            return

        self.declared_host_dirs = {
            path.name for path in hosts_root.iterdir() if path.is_dir()
        }

        top_level = sorted(hosts_root.glob("*/inventory.yaml"))
        top_level_set = {path.resolve() for path in top_level}
        nested = sorted(
            path
            for path in hosts_root.rglob("inventory.yaml")
            if path.resolve() not in top_level_set
        )
        nested_level = "FAIL" if self.strict else "WARN"
        for path in nested:
            self.add(
                nested_level,
                "NESTED_INVENTORY",
                path,
                "inventory is not a first-class hosts/<name>/inventory.yaml declaration",
            )

        for path in top_level:
            data = self._load_yaml(path)
            if data is None:
                continue
            if not isinstance(data, dict):
                self.add("FAIL", "YAML_ROOT_TYPE", path, "inventory root must be an object")
                continue

            inventory = Inventory(path=path, data=data)
            self.inventories.append(inventory)
            if data.get("api_version") != API_VERSION:
                level = "FAIL" if self.strict else "WARN"
                self.add(
                    level,
                    "LEGACY_INVENTORY",
                    path,
                    f"missing api_version {API_VERSION}",
                )
                continue

            inventory.schema_valid = self._validate_schema(path)
            if inventory.schema_valid:
                self._scan_forbidden_keys(inventory)

    def _load_yaml(self, path: Path) -> Any | None:
        yq = shutil.which("yq")
        if not yq:
            self.add("FAIL", "TOOL_MISSING", path, "required command yq is unavailable")
            return None
        result = subprocess.run(
            [yq, "-o=json", str(path)],
            cwd=self.root,
            text=True,
            capture_output=True,
            check=False,
        )
        if result.returncode:
            message = result.stderr.strip() or result.stdout.strip() or "unable to parse YAML"
            self.add("FAIL", "YAML_PARSE", path, message.splitlines()[0])
            return None
        try:
            return json.loads(result.stdout)
        except json.JSONDecodeError as error:
            self.add("FAIL", "YAML_JSON_PARSE", path, str(error))
            return None

    def _schema_command(self) -> list[str] | None:
        direct = shutil.which("check-jsonschema")
        if direct:
            return [direct]
        uvx = shutil.which("uvx")
        if uvx:
            return [uvx, "check-jsonschema"]
        return None

    def _validate_schema(self, path: Path) -> bool:
        command = self._schema_command()
        if command is None:
            self.add(
                "FAIL",
                "TOOL_MISSING",
                path,
                "check-jsonschema or uvx is required for schema validation",
            )
            return False
        result = subprocess.run(
            [*command, "--schemafile", str(self.schema), str(path)],
            cwd=self.root,
            text=True,
            capture_output=True,
            check=False,
        )
        if result.returncode:
            output = result.stderr.strip() or result.stdout.strip() or "schema validation failed"
            compact = " ".join(output.split())
            self.add("FAIL", "SCHEMA_INVALID", path, compact[:500])
            return False
        return True

    def _scan_forbidden_keys(self, inventory: Inventory) -> None:
        for key_path, key in walk_keys(inventory.data):
            if normalize_key(key) in FORBIDDEN_SECRET_KEYS:
                self.add(
                    "FAIL",
                    "INLINE_SECRET_KEY",
                    inventory.path,
                    f"forbidden key {key_path}; reference a secret manifest instead",
                )

    def _validate_cross_file(self, inventories: list[Inventory]) -> None:
        by_name: dict[str, Inventory] = {}
        notion_ids: dict[str, Inventory] = {}
        proxmox_ids: dict[tuple[str, int], Inventory] = {}

        for inventory in inventories:
            expected_name = inventory.path.parent.name
            if inventory.name != expected_name:
                self.add(
                    "FAIL",
                    "FOLDER_NAME_MISMATCH",
                    inventory.path,
                    f"metadata.name={inventory.name!r}, expected {expected_name!r}",
                )

            previous = by_name.get(inventory.name)
            if previous:
                self.add(
                    "FAIL",
                    "DUPLICATE_HOST_NAME",
                    inventory.path,
                    f"metadata.name also used by {self.relative(previous.path)}",
                )
            else:
                by_name[inventory.name] = inventory

            notion_id = inventory.data.get("spec", {}).get("notion", {}).get("page_id")
            if notion_id:
                previous_notion = notion_ids.get(notion_id)
                if previous_notion:
                    self.add(
                        "FAIL",
                        "DUPLICATE_NOTION_PAGE",
                        inventory.path,
                        f"Notion page also used by {self.relative(previous_notion.path)}",
                    )
                else:
                    notion_ids[notion_id] = inventory

            proxmox_identity = get_proxmox_identity(inventory)
            if proxmox_identity:
                previous_id = proxmox_ids.get(proxmox_identity)
                if previous_id:
                    cluster, vmid = proxmox_identity
                    self.add(
                        "FAIL",
                        "DUPLICATE_PROXMOX_ID",
                        inventory.path,
                        f"({cluster}, {vmid}) also used by {self.relative(previous_id.path)}",
                    )
                else:
                    proxmox_ids[proxmox_identity] = inventory

            self._validate_secret_manifest_ownership(inventory)
            self._validate_paths(inventory)
            self._validate_management_entrypoints(inventory)
            self._validate_just_commands(inventory)

        for inventory in inventories:
            spec = inventory.data.get("spec", {})
            controller = spec.get("management", {}).get("controller")
            if controller and controller not in by_name:
                self._add_missing_relation(
                    inventory,
                    controller,
                    "CONTROLLER_NOT_FOUND",
                    "management controller",
                )

            placement = spec.get("placement", {})
            hypervisor = placement.get("hypervisor")
            if hypervisor:
                parent = by_name.get(hypervisor)
                if parent is None:
                    self._add_missing_relation(
                        inventory,
                        hypervisor,
                        "PARENT_NOT_FOUND",
                        "hypervisor",
                    )
                elif parent.kind != "proxmox-node":
                    self.add(
                        "FAIL",
                        "PARENT_KIND_INVALID",
                        inventory.path,
                        f"hypervisor {hypervisor!r} has kind {parent.kind!r}, expected 'proxmox-node'",
                    )

            template = placement.get("template")
            if template:
                referenced = by_name.get(template.get("host", ""))
                if referenced is None:
                    self._add_missing_relation(
                        inventory,
                        template.get("host", ""),
                        "TEMPLATE_NOT_FOUND",
                        "template host",
                    )
                else:
                    self._validate_template_reference(inventory, referenced, template)

    def _add_missing_relation(
        self,
        inventory: Inventory,
        name: str,
        missing_code: str,
        relation: str,
    ) -> None:
        if name in self.declared_host_dirs:
            level = "FAIL" if self.strict else "WARN"
            self.add(
                level,
                "UNMIGRATED_RELATION",
                inventory.path,
                f"{relation} {name!r} exists under hosts/ but has no valid v1 inventory",
            )
        else:
            self.add(
                "FAIL",
                missing_code,
                inventory.path,
                f"{relation} {name!r} does not exist under hosts/",
            )

    def _validate_template_reference(
        self,
        inventory: Inventory,
        referenced: Inventory,
        template: dict[str, Any],
    ) -> None:
        if referenced.kind != "template":
            self.add(
                "FAIL",
                "TEMPLATE_KIND_INVALID",
                inventory.path,
                f"referenced host {referenced.name!r} has kind {referenced.kind!r}",
            )
            return

        placement = referenced.data.get("spec", {}).get("placement", {})
        key = "ctid" if "ctid" in template else "vmid"
        if template.get(key) != placement.get(key):
            self.add(
                "FAIL",
                "TEMPLATE_ID_MISMATCH",
                inventory.path,
                f"template {key}={template.get(key)!r}, expected {placement.get(key)!r}",
            )
        source_node = template.get("source_node")
        if source_node and source_node != placement.get("hypervisor"):
            self.add(
                "FAIL",
                "TEMPLATE_NODE_MISMATCH",
                inventory.path,
                f"template source_node={source_node!r}, expected {placement.get('hypervisor')!r}",
            )

    def _validate_secret_manifest_ownership(self, inventory: Inventory) -> None:
        manifest = inventory.data.get("spec", {}).get("secrets", {}).get("manifest")
        if not manifest:
            return

        provider = inventory.data.get("spec", {}).get("secrets", {}).get("provider")
        resolved = resolve_reference(self.root, inventory.path.parent, manifest)
        if provider == "sops" and resolved and resolved.is_file():
            try:
                encrypted = any(
                    line.startswith("sops:")
                    for line in resolved.read_text(encoding="utf-8").splitlines()
                )
            except UnicodeDecodeError:
                encrypted = False
            if not encrypted:
                self.add(
                    "FAIL",
                    "SECRET_MANIFEST_PLAINTEXT",
                    inventory.path,
                    f"SOPS manifest {manifest!r} has no top-level sops metadata",
                )

        if manifest == "repo://secrets/common.yaml":
            return

        if manifest.startswith("repo://"):
            repo_relative = manifest[len("repo://") :]
        else:
            repo_relative = f"hosts/{inventory.name}/{manifest}"

        host_prefix = f"hosts/{inventory.name}/"
        allowed_host_prefix = f"{host_prefix}secrets/"
        workload_pattern = re.compile(
            rf"^{re.escape(host_prefix)}services/[^/]+/secrets/[^/]+$"
        )
        if repo_relative.startswith(allowed_host_prefix) or workload_pattern.match(repo_relative):
            return

        self.add(
            "FAIL",
            "SECRET_MANIFEST_OWNERSHIP",
            inventory.path,
            "spec.secrets.manifest must be colocated under the owning host/workload "
            "or reference repo://secrets/common.yaml",
        )

    def _validate_paths(self, inventory: Inventory) -> None:
        for label, value in inventory_path_references(inventory.data):
            resolved = resolve_reference(self.root, inventory.path.parent, value)
            if resolved is None:
                self.add(
                    "FAIL",
                    "PATH_REFERENCE_INVALID",
                    inventory.path,
                    f"{label} has invalid path reference {value!r}",
                )
                continue
            if not resolved.exists():
                self.add(
                    "FAIL",
                    "PATH_NOT_FOUND",
                    inventory.path,
                    f"{label} points to missing {value!r}",
                )

    def _validate_management_entrypoints(self, inventory: Inventory) -> None:
        if inventory.data.get("metadata", {}).get("lifecycle") != "active":
            return
        management = inventory.data.get("spec", {}).get("management", {})
        for operation in ("provisioning", "apply"):
            entrypoint = management.get(operation, {}).get("entrypoint")
            if not entrypoint:
                continue
            resolved = resolve_reference(self.root, inventory.path.parent, entrypoint)
            if not resolved or not resolved.is_file():
                continue
            try:
                content = resolved.read_text(encoding="utf-8")
            except UnicodeDecodeError:
                continue
            marker = f"INFRA_PLACEHOLDER: {operation}"
            if marker in content:
                self.add(
                    "FAIL",
                    "MANAGEMENT_PLACEHOLDER",
                    inventory.path,
                    f"active management.{operation} references scaffold placeholder {entrypoint!r}",
                )

    def _validate_just_commands(self, inventory: Inventory) -> None:
        management = inventory.data.get("spec", {}).get("management", {})
        for operation in ("provisioning", "apply", "check"):
            command = management.get(operation, {}).get("command")
            if not command:
                continue
            parts = command.split()
            target = parts[1] if len(parts) > 1 and parts[0] == "just" else ""
            if not target or target not in self.just_targets:
                self.add(
                    "FAIL",
                    "JUST_TARGET_NOT_FOUND",
                    inventory.path,
                    f"management.{operation}.command references missing target {target!r}",
                )

    def _load_just_targets(self) -> set[str]:
        justfile = self.root / "justfile"
        if not justfile.is_file():
            return set()
        targets: set[str] = set()
        pattern = re.compile(r"^([A-Za-z0-9][A-Za-z0-9_-]*)(?:\s+[^:]*)?:\s*$")
        for line in justfile.read_text(encoding="utf-8").splitlines():
            match = pattern.match(line)
            if match:
                targets.add(match.group(1))
        return targets


def normalize_key(key: str) -> str:
    return re.sub(r"[^a-z0-9]+", "_", key.lower()).strip("_")


def walk_keys(value: Any, prefix: str = "") -> Iterable[tuple[str, str]]:
    if isinstance(value, dict):
        for key, child in value.items():
            key_path = f"{prefix}.{key}" if prefix else str(key)
            yield key_path, str(key)
            yield from walk_keys(child, key_path)
    elif isinstance(value, list):
        for index, child in enumerate(value):
            yield from walk_keys(child, f"{prefix}[{index}]")


def get_proxmox_identity(inventory: Inventory) -> tuple[str, int] | None:
    placement = inventory.data.get("spec", {}).get("placement", {})
    cluster = placement.get("cluster")
    if not cluster:
        return None
    identifier = placement.get("ctid") if "ctid" in placement else placement.get("vmid")
    if isinstance(identifier, int):
        return str(cluster), identifier
    return None


def inventory_path_references(data: dict[str, Any]) -> Iterable[tuple[str, str]]:
    spec = data.get("spec", {})
    os_source = spec.get("os", {}).get("configuration", {}).get("source")
    if os_source:
        yield "spec.os.configuration.source", os_source

    for index, workload in enumerate(spec.get("workloads", [])):
        source = workload.get("source")
        if source:
            yield f"spec.workloads[{index}].source", source

    backup = spec.get("backup", {})
    for key in ("source", "restore_runbook"):
        value = backup.get(key)
        if value:
            yield f"spec.backup.{key}", value

    manifest = spec.get("secrets", {}).get("manifest")
    if manifest:
        yield "spec.secrets.manifest", manifest

    backup_configuration = spec.get("backup", {}).get("configuration")
    if backup_configuration:
        yield "spec.backup.configuration", backup_configuration

    management = spec.get("management", {})
    for operation in ("provisioning", "apply", "check"):
        entrypoint = management.get(operation, {}).get("entrypoint")
        if entrypoint:
            yield f"spec.management.{operation}.entrypoint", entrypoint

    reconstruction = management.get("reconstruction", {})
    for key in ("runbook", "restore_documentation"):
        value = reconstruction.get(key)
        if value:
            yield f"spec.management.reconstruction.{key}", value


def resolve_reference(root: Path, host_dir: Path, reference: str) -> Path | None:
    if reference.startswith("repo://"):
        relative = reference[len("repo://") :]
        candidate = root / relative
    else:
        candidate = host_dir / reference
    resolved = candidate.resolve()
    try:
        resolved.relative_to(root)
    except ValueError:
        return None
    return resolved


def parse_args() -> argparse.Namespace:
    script_root = Path(__file__).resolve().parents[2]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=script_root, help="repository or fixture root")
    parser.add_argument(
        "--schema",
        type=Path,
        default=script_root / "schemas/host-inventory/v1.schema.json",
        help="v1 JSON Schema path",
    )
    parser.add_argument(
        "--strict",
        action="store_true",
        help="treat legacy and nested inventories as failures",
    )
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    return Validator(args.root, args.schema, args.strict).run()


if __name__ == "__main__":
    sys.exit(main())

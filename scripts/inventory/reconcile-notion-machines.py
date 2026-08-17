#!/usr/bin/env python3
"""Reconcile Notion Machines from Git inventories without deleting pages."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import time
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any


@dataclass
class Inventory:
    name: str
    path: Path
    data: dict[str, Any]

    @property
    def notion_id(self) -> str | None:
        return ((self.data.get("spec") or {}).get("notion") or {}).get("page_id")


class NotionClient:
    def api(self, path: str, *, method: str | None = None, body: dict[str, Any] | None = None) -> dict[str, Any]:
        command = ["ntn", "api", path]
        if method:
            command.extend(["-X", method])
        if body is not None:
            command.extend(["-d", json.dumps(body, separators=(",", ":"))])
        last_error = ""
        for attempt in range(4):
            result = subprocess.run(command, capture_output=True, text=True)
            if result.returncode == 0:
                return json.loads(result.stdout)
            last_error = (result.stderr or result.stdout).strip()
            if "429" not in last_error or attempt == 3:
                break
            time.sleep(2 ** attempt)
        raise RuntimeError(f"Notion API failed for {path}: {last_error}")

    def schema(self, data_source_id: str) -> dict[str, Any]:
        return self.api(f"v1/data_sources/{data_source_id}")

    def pages(self, data_source_id: str) -> list[dict[str, Any]]:
        pages: list[dict[str, Any]] = []
        cursor: str | None = None
        while True:
            body: dict[str, Any] = {"page_size": 100}
            if cursor:
                body["start_cursor"] = cursor
            response = self.api(f"v1/data_sources/{data_source_id}/query", body=body)
            pages.extend(response.get("results") or [])
            if not response.get("has_more"):
                return pages
            cursor = response.get("next_cursor")

    def update_page(self, page_id: str, properties: dict[str, Any]) -> dict[str, Any]:
        return self.api(f"v1/pages/{page_id}", method="PATCH", body={"properties": properties})

    def create_page(self, data_source_id: str, properties: dict[str, Any]) -> dict[str, Any]:
        return self.api(
            "v1/pages",
            method="POST",
            body={"parent": {"type": "data_source_id", "data_source_id": data_source_id}, "properties": properties},
        )


def load_yaml(path: Path) -> dict[str, Any]:
    result = subprocess.run(["yq", "-o=json", str(path)], check=True, capture_output=True, text=True)
    value = json.loads(result.stdout)
    if not isinstance(value, dict):
        raise ValueError(f"inventory is not a mapping: {path}")
    return value


def load_inventories(root: Path) -> list[Inventory]:
    inventories: list[Inventory] = []
    for path in sorted((root / "hosts").glob("*/inventory.yaml")):
        data = load_yaml(path)
        name = str((data.get("metadata") or {}).get("name") or "")
        if not name:
            raise ValueError(f"missing metadata.name: {path}")
        inventories.append(Inventory(name, path, data))
    return inventories


def title_text(page: dict[str, Any]) -> str:
    prop = (page.get("properties") or {}).get("name") or {}
    return "".join(str(item.get("plain_text") or "") for item in prop.get("title") or [])


def normalized_title(value: str) -> str:
    match = re.search(r"[a-z0-9]+(?:-[a-z0-9]+)*", value.lower())
    return match.group(0) if match else ""


def rich_text(value: str) -> dict[str, Any]:
    return {"rich_text": [{"type": "text", "text": {"content": value}}] if value else []}


def title_property(value: str) -> dict[str, Any]:
    return {"title": [{"type": "text", "text": {"content": value}}]}


def select_property(value: str | None) -> dict[str, Any]:
    return {"select": {"name": value} if value else None}


def number_property(value: int | float | None) -> dict[str, Any]:
    return {"number": value}


def type_for(inventory: Inventory) -> str:
    kind = inventory.data["kind"]
    spec = inventory.data.get("spec") or {}
    if kind == "proxmox-lxc":
        return "container:lxc"
    if kind == "proxmox-qemu":
        return "vm"
    if kind == "proxmox-node":
        return "server"
    if kind == "template":
        return "container:lxc-template" if (spec.get("placement") or {}).get("guest_type") == "lxc" else "vm:template"
    if kind == "external-device":
        return "smartphone"
    if kind == "physical":
        return "pc:laptop" if inventory.name == "marigold" else "pc:fix"
    raise ValueError(f"unsupported Notion machine type for {inventory.name}: {kind}")


def object_id(inventory: Inventory) -> int | None:
    placement = (inventory.data.get("spec") or {}).get("placement") or {}
    value = placement.get("vmid", placement.get("ctid"))
    return int(value) if value is not None else None


def desired_properties(inventory: Inventory, page_ids: dict[str, str], config: dict[str, Any]) -> dict[str, Any]:
    metadata = inventory.data.get("metadata") or {}
    spec = inventory.data.get("spec") or {}
    resources = spec.get("resources") or {}
    placement = spec.get("placement") or {}
    environment = config["environment_map"].get(str(metadata.get("environment")))
    status = config["status_map"].get(str(metadata.get("lifecycle")))
    architecture = config["architecture_map"].get(str(resources.get("architecture")))
    hypervisor = placement.get("hypervisor")
    parent_relation: list[dict[str, str]] = []
    if hypervisor:
        parent_id = page_ids.get(str(hypervisor))
        if not parent_id:
            raise ValueError(f"missing Notion parent page for {inventory.name}: {hypervisor}")
        parent_relation = [{"id": parent_id}]
    return {
        "name": title_property(inventory.name),
        "description": rich_text(str(metadata.get("description") or "")),
        "environment": select_property(environment),
        "status": select_property(status),
        "type": select_property(type_for(inventory)),
        "nature": select_property("physical" if inventory.data["kind"] in {"physical", "external-device"} else "virtual"),
        "architecture": select_property(architecture),
        "size_disk": number_property(resources.get("disk_gb")),
        "vmid": number_property(object_id(inventory)),
        "tags": {"multi_select": [{"name": str(tag)} for tag in sorted(metadata.get("tags") or [])]},
        "parent": {"relation": parent_relation},
    }


def current_value(prop: dict[str, Any]) -> Any:
    prop_type = prop.get("type")
    if prop_type == "title" or "title" in prop:
        return "".join(str(item.get("plain_text") or "") for item in prop.get("title") or [])
    if prop_type == "rich_text" or "rich_text" in prop:
        return "".join(str(item.get("plain_text") or "") for item in prop.get("rich_text") or [])
    if prop_type == "select" or "select" in prop:
        return (prop.get("select") or {}).get("name")
    if prop_type == "number" or "number" in prop:
        return prop.get("number")
    if prop_type == "multi_select" or "multi_select" in prop:
        return sorted(str(item.get("name")) for item in prop.get("multi_select") or [])
    if prop_type == "relation" or "relation" in prop:
        return sorted(str(item.get("id")) for item in prop.get("relation") or [])
    return None


def desired_value(prop: dict[str, Any]) -> Any:
    if "title" in prop:
        return "".join(item["text"]["content"] for item in prop["title"])
    if "rich_text" in prop:
        return "".join(item["text"]["content"] for item in prop["rich_text"])
    if "select" in prop:
        return (prop["select"] or {}).get("name")
    if "number" in prop:
        return prop["number"]
    if "multi_select" in prop:
        return sorted(str(item["name"]) for item in prop["multi_select"])
    if "relation" in prop:
        return sorted(str(item["id"]) for item in prop["relation"])
    return None


def build_mapping(inventories: list[Inventory], pages: list[dict[str, Any]]) -> tuple[dict[str, str], list[str], list[dict[str, Any]]]:
    page_by_id = {str(page["id"]): page for page in pages}
    mapping: dict[str, str] = {}
    assigned: set[str] = set()
    for inventory in inventories:
        if inventory.notion_id:
            if inventory.notion_id not in page_by_id:
                raise ValueError(f"Notion page is inaccessible for {inventory.name}: {inventory.notion_id}")
            if inventory.notion_id in assigned:
                raise ValueError(f"duplicate Notion page binding: {inventory.notion_id}")
            mapping[inventory.name] = inventory.notion_id
            assigned.add(inventory.notion_id)
    candidates: dict[str, list[dict[str, Any]]] = {}
    for page in pages:
        if str(page["id"]) in assigned:
            continue
        candidates.setdefault(normalized_title(title_text(page)), []).append(page)
    missing: list[str] = []
    for inventory in inventories:
        if inventory.name in mapping:
            continue
        matches = candidates.get(inventory.name, [])
        if len(matches) > 1:
            raise ValueError(f"ambiguous Notion title match for {inventory.name}: {[page['id'] for page in matches]}")
        if matches:
            page_id = str(matches[0]["id"])
            mapping[inventory.name] = page_id
            assigned.add(page_id)
        else:
            missing.append(inventory.name)
    orphans = [page for page in pages if str(page["id"]) not in assigned]
    return mapping, missing, orphans


def hash_plan(plan_core: dict[str, Any]) -> str:
    return hashlib.sha256(json.dumps(plan_core, sort_keys=True, separators=(",", ":")).encode()).hexdigest()[:16]


def filter_plan(plan: dict[str, Any], host: str) -> dict[str, Any]:
    core = {
        "data_source_id": plan["data_source_id"],
        "bindings": [item for item in plan["bindings"] if item["host"] == host],
        "creates": [item for item in plan["creates"] if item["host"] == host],
        "updates": [item for item in plan["updates"] if item["host"] == host],
        "orphans": plan["orphans"],
    }
    return {**core, "hash": hash_plan(core)}


def build_plan(inventories: list[Inventory], pages: list[dict[str, Any]], config: dict[str, Any]) -> dict[str, Any]:
    mapping, missing, orphans = build_mapping(inventories, pages)
    page_by_id = {str(page["id"]): page for page in pages}
    page_ids_for_desired = dict(mapping)
    page_ids_for_desired.update({name: f"CREATE:{name}" for name in missing})
    creates: list[dict[str, Any]] = []
    updates: list[dict[str, Any]] = []
    bindings: list[dict[str, str]] = []
    for inventory in inventories:
        page_id = mapping.get(inventory.name)
        target_binding = page_id or f"CREATE:{inventory.name}"
        if inventory.notion_id != target_binding:
            bindings.append({"host": inventory.name, "page_id": target_binding})
        desired = desired_properties(inventory, page_ids_for_desired, config)
        if not page_id:
            creates.append({"host": inventory.name, "properties": desired})
            continue
        page = page_by_id[page_id]
        changed: dict[str, dict[str, Any]] = {}
        before: dict[str, Any] = {}
        for name, value in desired.items():
            actual_prop = (page.get("properties") or {}).get(name) or {}
            actual = current_value(actual_prop)
            expected = desired_value(value)
            comparable_actual = normalized_title(actual) if name == "name" and isinstance(actual, str) else actual
            comparable_expected = normalized_title(expected) if name == "name" and isinstance(expected, str) else expected
            if comparable_actual != comparable_expected:
                changed[name] = value
                before[name] = actual
        if changed:
            updates.append({"host": inventory.name, "page_id": page_id, "properties": changed, "before": before})
    plan_core = {
        "data_source_id": config["data_source_id"],
        "bindings": sorted(bindings, key=lambda item: item["host"]),
        "creates": sorted(creates, key=lambda item: item["host"]),
        "updates": sorted(updates, key=lambda item: item["host"]),
        "orphans": sorted(
            [{"page_id": str(page["id"]), "title": title_text(page)} for page in orphans], key=lambda item: item["page_id"]
        ),
    }
    return {**plan_core, "hash": hash_plan(plan_core)}


def validate_schema(schema: dict[str, Any], config: dict[str, Any]) -> None:
    properties = schema.get("properties") or {}
    expected_types = {
        "name": "title",
        "description": "rich_text",
        "environment": "select",
        "status": "select",
        "type": "select",
        "nature": "select",
        "architecture": "select",
        "size_disk": "number",
        "vmid": "number",
        "tags": "multi_select",
        "parent": "relation",
    }
    for name in config["managed_properties"]:
        actual = (properties.get(name) or {}).get("type")
        if actual != expected_types[name]:
            raise ValueError(f"Notion schema mismatch for {name}: actual={actual} expected={expected_types[name]}")


def write_inventory_binding(inventory: Inventory, page_id: str, database_name: str) -> None:
    expression = f'.spec.notion = {{"database": "{database_name}", "page_id": "{page_id}"}}'
    original = inventory.path.read_text()
    if original.lstrip().startswith("{"):
        result = subprocess.run(
            ["yq", "-o=json", "-I=2", expression, str(inventory.path)], check=True, capture_output=True, text=True
        )
        rendered = result.stdout
    else:
        block = f"  notion:\n    database: {database_name}\n    page_id: {page_id}\n"
        existing = re.compile(r"(?m)^  notion:\n    database: [^\n]+\n    page_id: [^\n]+\n?")
        if existing.search(original):
            rendered = existing.sub(block, original, count=1)
        else:
            rendered = original.rstrip() + "\n\n" + block
        # Parse the rendered document before replacing the original file.
        temporary_validation = inventory.path.with_name(f".{inventory.path.name}.validate-{os.getpid()}")
        temporary_validation.write_text(rendered)
        try:
            load_yaml(temporary_validation)
        finally:
            temporary_validation.unlink(missing_ok=True)
    temporary = inventory.path.with_name(f".{inventory.path.name}.notion-{os.getpid()}")
    temporary.write_text(rendered)
    temporary.chmod(inventory.path.stat().st_mode & 0o777)
    os.replace(temporary, inventory.path)


def write_evidence(directory: Path, plan: dict[str, Any]) -> Path:
    directory.mkdir(parents=True, exist_ok=True)
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    path = directory / f"{stamp}-notion-machines-{plan['hash']}.json"
    temporary = directory / f".{path.name}.tmp-{os.getpid()}"
    temporary.write_text(json.dumps(plan, indent=2, sort_keys=True) + "\n")
    temporary.chmod(0o600)
    os.replace(temporary, path)
    return path


def print_plan(plan: dict[str, Any]) -> None:
    print(f"Notion Machines plan hash: {plan['hash']}")
    print(f"  inventory bindings: {len(plan['bindings'])}")
    print(f"  pages to create: {len(plan['creates'])}")
    print(f"  pages to update: {len(plan['updates'])}")
    print(f"  orphan pages reported only: {len(plan['orphans'])}")
    for item in plan["creates"]:
        print(f"  CREATE {item['host']}")
    for item in plan["updates"]:
        print(f"  UPDATE {item['host']}: {','.join(sorted(item['properties']))}")
    for item in plan["orphans"]:
        print(f"  ORPHAN {item['page_id']} {item['title']!r} (no delete/archive action)")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=("check", "plan", "apply"), nargs="?", default="plan")
    parser.add_argument("--confirm")
    parser.add_argument("--host")
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--config", type=Path)
    parser.add_argument("--schema-file", type=Path)
    parser.add_argument("--pages-file", type=Path)
    parser.add_argument("--evidence-dir", type=Path)
    args = parser.parse_args()
    try:
        root = args.root.resolve()
        config_path = args.config or root / "scripts/inventory/notion-machines-config.json"
        config = json.loads(config_path.read_text())
        inventories = load_inventories(root)
        client = NotionClient()
        schema = json.loads(args.schema_file.read_text()) if args.schema_file else client.schema(config["data_source_id"])
        pages = json.loads(args.pages_file.read_text()) if args.pages_file else client.pages(config["data_source_id"])
        if isinstance(pages, dict):
            pages = pages.get("results") or pages.get("pages") or []
        validate_schema(schema, config)
        plan = build_plan(inventories, pages, config)
        if args.host:
            if args.host not in {inventory.name for inventory in inventories}:
                raise ValueError(f"unknown host filter: {args.host}")
            plan = filter_plan(plan, args.host)
        print_plan(plan)
        if args.mode == "check":
            if plan["bindings"] or plan["creates"] or plan["updates"]:
                print("Notion Machines drift detected", file=sys.stderr)
                return 1
            print("Notion Machines check passed; orphan pages remain report-only")
            return 0
        if args.mode == "plan":
            print("DRY RUN: no Notion page or inventory file was modified.")
            print(f"Apply confirmation: Machines:{plan['hash']}")
            return 0
        if args.pages_file or args.schema_file:
            raise ValueError("apply refuses fixture files")
        if args.confirm != f"Machines:{plan['hash']}":
            raise ValueError(f"apply requires --confirm Machines:{plan['hash']}")
        evidence_dir = args.evidence_dir or Path.home() / ".local/state/infra/notion-machines"
        evidence_path = write_evidence(evidence_dir, plan)
        print(f"Evidence: {evidence_path}")
        print(f"Evidence sha256: {hashlib.sha256(evidence_path.read_bytes()).hexdigest()}")
        inventory_by_name = {inventory.name: inventory for inventory in inventories}
        mapping, _, _ = build_mapping(inventories, pages)
        for create in plan["creates"]:
            response = client.create_page(config["data_source_id"], create["properties"])
            page_id = str(response["id"])
            mapping[create["host"]] = page_id
            print(f"CREATED {create['host']} {page_id}")
        # Recompute relation payloads with real IDs, then update every existing page that drifted.
        live_pages = client.pages(config["data_source_id"])
        live_mapping, missing_after_create, _ = build_mapping(inventories, live_pages)
        live_mapping.update(mapping)
        target_names = {args.host} if args.host else {inventory.name for inventory in inventories}
        unresolved_targets = sorted(target_names.intersection(missing_after_create))
        if unresolved_targets:
            raise ValueError(f"created pages could not be resolved: {unresolved_targets}")
        live_by_id = {str(page["id"]): page for page in live_pages}
        for inventory in inventories:
            if inventory.name not in target_names:
                continue
            page_id = live_mapping[inventory.name]
            desired = desired_properties(inventory, live_mapping, config)
            page = live_by_id[page_id]
            changed = {
                name: value
                for name, value in desired.items()
                if current_value((page.get("properties") or {}).get(name) or {}) != desired_value(value)
            }
            if changed:
                client.update_page(page_id, changed)
                print(f"UPDATED {inventory.name}: {','.join(sorted(changed))}")
        for inventory in inventories:
            if inventory.name not in target_names:
                continue
            page_id = live_mapping[inventory.name]
            if inventory.notion_id != page_id:
                write_inventory_binding(inventory, page_id, config["database_name"])
                print(f"BOUND {inventory.name}: {page_id}")
        print("Notion Machines apply completed. No page was deleted, archived or moved to trash.")
    except (OSError, ValueError, KeyError, RuntimeError, subprocess.CalledProcessError, json.JSONDecodeError) as error:
        print(f"Notion Machines reconciliation failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

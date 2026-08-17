#!/usr/bin/env python3
from __future__ import annotations

import importlib.util
import json
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/inventory/reconcile-notion-machines.py"
CONFIG = json.loads((ROOT / "scripts/inventory/notion-machines-config.json").read_text())

spec = importlib.util.spec_from_file_location("notion_reconcile", SCRIPT)
assert spec and spec.loader
module = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = module
spec.loader.exec_module(module)


def inventory(path: Path, name: str, kind: str, page_id: str | None = None, hypervisor: str | None = None) -> module.Inventory:
    placement: dict = {"cluster": "homelab", "platform": "proxmox"}
    if kind == "proxmox-node":
        placement["location"] = "home"
    else:
        placement.update({"hypervisor": hypervisor, "vmid": 111, "storage": "local-zfs"})
    data = {
        "api_version": "infra.jeremiealcaraz.com/v1",
        "kind": kind,
        "metadata": {
            "name": name,
            "lifecycle": "active",
            "environment": "production" if kind == "proxmox-node" else "sandbox",
            "description": f"{name} description",
            "tags": [name, "test"],
        },
        "spec": {
            "placement": placement,
            "resources": {"architecture": "amd64", "cores": 2, "memory_mb": 4096, "disk_gb": 40},
        },
    }
    if page_id:
        data["spec"]["notion"] = {"database": "Machines", "page_id": page_id}
    return module.Inventory(name, path, data)


def prop(name: str, value):
    if name == "name":
        return {"type": "title", "title": [{"plain_text": value}]}
    if name == "description":
        return {"type": "rich_text", "rich_text": [{"plain_text": value}]}
    if name in {"environment", "status", "type", "nature", "architecture"}:
        return {"type": "select", "select": {"name": value} if value else None}
    if name in {"size_disk", "vmid"}:
        return {"type": "number", "number": value}
    if name == "tags":
        return {"type": "multi_select", "multi_select": [{"name": item} for item in value]}
    if name == "parent":
        return {"type": "relation", "relation": [{"id": item} for item in value]}
    raise AssertionError(name)


def page(page_id: str, title: str, properties: dict | None = None) -> dict:
    values = {"name": prop("name", title)}
    values.update(properties or {})
    return {"id": page_id, "properties": values, "in_trash": False}


def schema() -> dict:
    types = {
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
    return {"properties": {name: {"type": value} for name, value in types.items()}}


def main() -> None:
    assert module.normalized_title("bellflower 🟢") == "bellflower"
    assert module.normalized_title("seedling⚪") == "seedling"
    assert module.normalized_title("nixos-minimal-iso ⚪") == "nixos-minimal-iso"
    module.validate_schema(schema(), CONFIG)
    broken = schema()
    broken["properties"]["vmid"]["type"] = "rich_text"
    try:
        module.validate_schema(broken, CONFIG)
        raise AssertionError("schema mismatch was accepted")
    except ValueError as error:
        assert "schema mismatch" in str(error)

    with tempfile.TemporaryDirectory() as temp:
        temp_path = Path(temp)
        crocus = inventory(temp_path / "crocus.json", "crocus", "proxmox-node", "page-crocus")
        bellflower = inventory(temp_path / "bellflower.json", "bellflower", "proxmox-qemu", hypervisor="crocus")
        snowdrop = inventory(temp_path / "snowdrop.json", "snowdrop", "proxmox-qemu", hypervisor="crocus")
        inventories = [bellflower, crocus, snowdrop]
        pages = [
            page("page-crocus", "crocus 🟢"),
            page(
                "page-bellflower",
                "bellflower 🟢",
                {
                    "services": {"type": "relation", "relation": [{"id": "unmanaged-service"}]},
                    "vmid": prop("vmid", 119),
                },
            ),
            page("page-orphan", "rhizanthella 🟢"),
        ]
        plan = module.build_plan(inventories, pages, CONFIG)
        assert plan["hash"] == module.build_plan(inventories, pages, CONFIG)["hash"]
        pilot = module.filter_plan(plan, "bellflower")
        assert [item["host"] for item in pilot["updates"]] == ["bellflower"]
        assert [item["host"] for item in pilot["bindings"]] == ["bellflower"]
        assert pilot["creates"] == []
        assert pilot["hash"] != plan["hash"]
        assert [item["host"] for item in plan["creates"]] == ["snowdrop"]
        assert {item["host"] for item in plan["bindings"]} == {"bellflower", "snowdrop"}
        assert [item["title"] for item in plan["orphans"]] == ["rhizanthella 🟢"]
        bellflower_update = next(item for item in plan["updates"] if item["host"] == "bellflower")
        assert "vmid" in bellflower_update["properties"]
        assert "name" not in bellflower_update["properties"]
        assert "services" not in bellflower_update["properties"]
        assert module.desired_value(bellflower_update["properties"]["parent"]) == ["page-crocus"]

        ambiguous_pages = pages + [page("page-bellflower-2", "bellflower 🔴")]
        try:
            module.build_mapping(inventories, ambiguous_pages)
            raise AssertionError("ambiguous title was accepted")
        except ValueError as error:
            assert "ambiguous" in str(error)

        inaccessible = inventory(temp_path / "bad.json", "bad", "proxmox-node", "missing-page")
        try:
            module.build_mapping([inaccessible], pages)
            raise AssertionError("inaccessible page ID was accepted")
        except ValueError as error:
            assert "inaccessible" in str(error)

        json_path = temp_path / "host.json"
        json_path.write_text(json.dumps(crocus.data, indent=2) + "\n")
        bound = module.Inventory("crocus", json_path, crocus.data)
        module.write_inventory_binding(bound, "stable-page", "Machines")
        value = json.loads(json_path.read_text())
        assert value["spec"]["notion"] == {"database": "Machines", "page_id": "stable-page"}

        yaml_path = temp_path / "host.yaml"
        yaml_path.write_text("api_version: infra.jeremiealcaraz.com/v1\nkind: physical\nmetadata:\n  name: test\nspec:\n  management: {}\n")
        bound_yaml = module.Inventory("test", yaml_path, module.load_yaml(yaml_path))
        module.write_inventory_binding(bound_yaml, "stable-yaml", "Machines")
        assert module.load_yaml(yaml_path)["spec"]["notion"]["page_id"] == "stable-yaml"

    source = SCRIPT.read_text()
    assert "delete_page" not in source
    assert "archive_page" not in source
    assert '"in_trash": true' not in source.lower()
    assert '"archived": true' not in source.lower()
    print("Notion Machines reconciliation tests passed")


if __name__ == "__main__":
    main()

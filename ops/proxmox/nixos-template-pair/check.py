#!/usr/bin/env python3
"""Read-only semantic drift check for the node-local NixOS QEMU templates."""

from __future__ import annotations

import argparse
import json
import re
import shutil
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Any

ROLE_TAG = "nixos-minimal-template"
EXPECTED_DESCRIPTION = "Node-local NixOS minimal QEMU template paired across Crocus and Muscari."


@dataclass(frozen=True)
class Template:
    host: str
    node: str
    vmid: int
    tags: tuple[str, ...]


def load_yaml(path: Path) -> dict[str, Any]:
    result = subprocess.run(["yq", "-o=json", str(path)], check=True, capture_output=True, text=True)
    value = json.loads(result.stdout)
    if not isinstance(value, dict):
        raise ValueError(f"inventory is not a mapping: {path}")
    return value


def discover(root: Path, selected: str | None) -> list[Template]:
    templates: list[Template] = []
    for inventory in sorted((root / "hosts").glob("*/inventory.yaml")):
        data = load_yaml(inventory)
        metadata = data.get("metadata") or {}
        tags = metadata.get("tags") or []
        if data.get("kind") != "template" or ROLE_TAG not in tags:
            continue
        host = metadata.get("name")
        placement = (data.get("spec") or {}).get("placement") or {}
        node = placement.get("hypervisor")
        vmid = placement.get("vmid")
        if host != inventory.parent.name or not isinstance(node, str) or not isinstance(vmid, int):
            raise ValueError(f"invalid template identity in {inventory}")
        templates.append(Template(host, node, vmid, tuple(sorted(str(tag) for tag in tags))))
    if selected:
        templates = [template for template in templates if template.host == selected]
    if not templates:
        raise ValueError(f"no {ROLE_TAG} inventory found" + (f" for {selected}" if selected else ""))
    if not selected and len(templates) != 2:
        raise ValueError(f"expected exactly two {ROLE_TAG} inventories, found {len(templates)}")
    return templates


def live_config(template: Template) -> dict[str, Any]:
    config_result = subprocess.run(
        [
            "ssh",
            "-o",
            "BatchMode=yes",
            f"root@{template.node}",
            f"pvesh get /nodes/{template.node}/qemu/{template.vmid}/config --output-format=json",
        ],
        check=True,
        capture_output=True,
        text=True,
    )
    status_result = subprocess.run(
        [
            "ssh",
            "-o",
            "BatchMode=yes",
            f"root@{template.node}",
            f"qm status {template.vmid}",
        ],
        check=True,
        capture_output=True,
        text=True,
    )
    config = json.loads(config_result.stdout)
    status_line = status_result.stdout.strip()
    config["_status"] = status_line.removeprefix("status: ")
    return config


def option_map(value: object) -> tuple[str, dict[str, str]]:
    text = str(value or "")
    parts = text.split(",") if text else []
    head = parts[0] if parts else ""
    options: dict[str, str] = {}
    for part in parts[1:]:
        if "=" in part:
            key, option_value = part.split("=", 1)
            options[key] = option_value
    return head, options


def errors(template: Template, config: dict[str, Any]) -> list[str]:
    found: list[str] = []

    def expect(field: str, expected: object, actual: object | None = None) -> None:
        value = config.get(field) if actual is None else actual
        if str(value) != str(expected):
            found.append(f"{field}: actual={value!r} expected={expected!r}")

    expect("name", template.host)
    expect("_status", "stopped")
    expect("template", "1")
    expect("machine", "q35")
    expect("ostype", "l26")
    expect("bios", "ovmf")
    expect("agent", "1", str(config.get("agent", "")).split(",", 1)[0])
    expect("numa", "0")
    expect("serial0", "socket")
    expect("cores", "4")
    expect("memory", "4096")
    expect("sockets", "1")
    expect("cpu", "x86-64-v2-AES")
    expect("scsihw", "virtio-scsi-single")
    expect("description", EXPECTED_DESCRIPTION)

    boot = str(config.get("boot", ""))
    boot_order = boot.removeprefix("order=")
    if boot_order != "scsi0;net0":
        found.append(f"boot: actual={boot!r} expected='order=scsi0;net0'")

    ide2 = str(config.get("ide2", ""))
    if ide2 and not re.match(r"^none(?:,media=cdrom)?$", ide2):
        found.append(f"ide2: installer/media still attached: {ide2!r}")

    scsi_head, scsi_options = option_map(config.get("scsi0"))
    if not scsi_head.startswith("local-zfs:"):
        found.append(f"scsi0: expected node-local local-zfs, got {scsi_head!r}")
    for key, expected in (("size", "32G"), ("serial", "learnix-root")):
        if scsi_options.get(key) != expected:
            found.append(f"scsi0.{key}: actual={scsi_options.get(key)!r} expected={expected!r}")

    efi_head, efi_options = option_map(config.get("efidisk0"))
    if not efi_head.startswith("local-zfs:"):
        found.append(f"efidisk0: expected node-local local-zfs, got {efi_head!r}")
    for key, expected in (("efitype", "4m"), ("pre-enrolled-keys", "1")):
        if efi_options.get(key) != expected:
            found.append(f"efidisk0.{key}: actual={efi_options.get(key)!r} expected={expected!r}")

    net_head, net_options = option_map(config.get("net0"))
    if not net_head.startswith("virtio="):
        found.append(f"net0: expected virtio adapter, got {net_head!r}")
    for key, expected in (("bridge", "vmbr0"), ("firewall", "1"), ("link_down", "1")):
        if net_options.get(key) != expected:
            found.append(f"net0.{key}: actual={net_options.get(key)!r} expected={expected!r}")

    actual_tags = tuple(sorted(filter(None, str(config.get("tags", "")).split(";"))))
    if actual_tags != template.tags:
        found.append(f"tags: actual={actual_tags!r} expected={template.tags!r}")
    return found


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[3])
    parser.add_argument("--host")
    parser.add_argument("--fixture-dir", type=Path)
    args = parser.parse_args()
    if shutil.which("yq") is None:
        print("yq is required", file=sys.stderr)
        return 1
    try:
        templates = discover(args.root.resolve(), args.host)
        failures: list[str] = []
        for template in templates:
            if args.fixture_dir:
                config = json.loads((args.fixture_dir / f"{template.host}.json").read_text())
            else:
                config = live_config(template)
            template_errors = errors(template, config)
            if template_errors:
                failures.extend(f"{template.host}: {message}" for message in template_errors)
            else:
                print(f"OK {template.host}: {template.node} VMID {template.vmid} matches the NixOS template profile")
        if failures:
            for failure in failures:
                print(f"DRIFT {failure}", file=sys.stderr)
            return 1
    except (ValueError, OSError, subprocess.CalledProcessError, json.JSONDecodeError) as error:
        print(f"template pair check failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

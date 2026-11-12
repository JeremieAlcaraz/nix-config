#!/usr/bin/env python3
"""Plan a durable first-class LXC host without mutating Git or runtime state."""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path
from typing import Any

DEFAULT_TEMPLATE = "local:vztmpl/debian-12-standard_12.12-1_amd64.tar.zst"
RUNTIMES = {"native-systemd", "process-compose", "podman", "nerdctl", "external", "none"}
CODE_SOURCES = {"remote", "mutagen", "sync", "local", "deployed", "unknown"}
NAME_RE = re.compile(r"^[a-z][a-z0-9-]*$")


def run_json(command: list[str]) -> Any:
    result = subprocess.run(command, check=True, capture_output=True, text=True)
    return json.loads(result.stdout)


def load_json(path: Path | None, label: str) -> Any:
    if path is None:
        raise ValueError(f"missing {label} fixture")
    return json.loads(path.read_text())


def collect_live(hypervisor: str) -> tuple[dict[str, Any], dict[str, Any]]:
    resources = run_json(
        ["ssh", "-o", "BatchMode=yes", f"root@{hypervisor}", "pvesh", "get", "/cluster/resources", "--output-format=json"]
    )
    templates = run_json(
        [
            "ssh",
            "-o",
            "BatchMode=yes",
            f"root@{hypervisor}",
            "pvesh",
            "get",
            f"/nodes/{hypervisor}/storage/local/content",
            "--content",
            "vztmpl",
            "--output-format=json",
        ]
    )
    tailscale = run_json(["tailscale", "status", "--json"])
    return {"resources": resources, "templates": templates}, tailscale


def inventory_identities(root: Path) -> tuple[set[str], set[int]]:
    names: set[str] = set()
    ids: set[int] = set()
    for path in sorted((root / "hosts").glob("*/inventory.yaml")):
        data = run_json(["yq", "-o=json", str(path)])
        names.add(str((data.get("metadata") or {}).get("name", path.parent.name)).lower())
        placement = (data.get("spec") or {}).get("placement") or {}
        for key in ("ctid", "vmid"):
            if isinstance(placement.get(key), int):
                ids.add(placement[key])
    return names, ids


def tailscale_names(status: dict[str, Any]) -> set[str]:
    result: set[str] = set()
    devices: list[dict[str, Any]] = []
    if isinstance(status.get("Self"), dict):
        devices.append(status["Self"])
    if isinstance(status.get("Peer"), dict):
        devices.extend(value for value in status["Peer"].values() if isinstance(value, dict))
    for device in devices:
        hostname = str(device.get("HostName") or "").lower()
        dns = str(device.get("DNSName") or "").rstrip(".").lower()
        if hostname:
            result.add(hostname)
        if dns:
            result.add(dns)
            result.add(dns.split(".", 1)[0])
    return result


def notion_titles(document: Any) -> set[str]:
    if not isinstance(document, dict):
        return set()
    values = document.get("titles") or []
    return {str(value).strip().lower() for value in values if str(value).strip()}


def next_cluster_id(used: set[int]) -> int:
    candidate = max(used | {99}) + 1
    while candidate in used:
        candidate += 1
    return candidate


def bool_text(value: bool) -> str:
    return "true" if value else "false"


def build_plan(args: argparse.Namespace, root: Path, proxmox: dict[str, Any], tailscale: dict[str, Any], notion: Any) -> dict[str, Any]:
    git_names, git_ids = inventory_identities(root)
    resources = proxmox.get("resources") or []
    live_names = {str(item.get("name") or "").lower() for item in resources if item.get("name")}
    live_ids = {int(item["vmid"]) for item in resources if isinstance(item.get("vmid"), int)}
    nodes = {str(item.get("node")) for item in resources if item.get("type") == "node"}
    ts_names = tailscale_names(tailscale)
    ntn_titles = notion_titles(notion)

    collisions: list[str] = []
    if (root / "hosts" / args.host).exists() or args.host in git_names:
        collisions.append(f"Git host identity already exists: {args.host}")
    if args.host in live_names:
        collisions.append(f"Proxmox object name already exists: {args.host}")
    if args.host in ts_names or f"{args.host}host.tailnet.example" in ts_names:
        collisions.append(f"Tailscale identity already exists: {args.host}")
    if args.host in ntn_titles:
        collisions.append(f"Notion Machines title already exists: {args.host}")
    if nodes and args.hypervisor not in nodes:
        collisions.append(f"Proxmox node is absent: {args.hypervisor}")

    used_ids = git_ids | live_ids
    ctid = args.ctid if args.ctid is not None else next_cluster_id(used_ids)
    if ctid in git_ids:
        collisions.append(f"CTID is already declared in Git: {ctid}")
    if ctid in live_ids:
        collisions.append(f"CTID is already present in Proxmox: {ctid}")

    template_volids = {str(item.get("volid") or item.get("volume") or "") for item in proxmox.get("templates") or []}
    template_state = "present" if args.os_template in template_volids else "download-required"

    if collisions:
        raise ValueError("; ".join(collisions))

    onboot = args.onboot == "true" or (args.onboot == "auto" and args.environment == "production")
    protection = args.protection == "true"
    scaffold_args = [
        "./ops/proxmox/lxc-app-host/scaffold.sh",
        "--host", args.host,
        "--workload", args.workload,
        "--ctid", str(ctid),
        "--hypervisor", args.hypervisor,
        "--port", str(args.port),
        "--service", "minimal",
        "--environment", args.environment,
        "--runtime", args.runtime,
        "--code-source", args.code_source,
        "--os-template", args.os_template,
        "--onboot", bool_text(onboot),
        "--protection", bool_text(protection),
        "--cores", str(args.cores),
        "--memory-mb", str(args.memory_mb),
        "--swap-mb", str(args.swap_mb),
        "--disk-gb", str(args.disk_gb),
    ]
    dry_run = " ".join(scaffold_args + ["--mode", "dry-run"])
    repository_apply = " ".join(scaffold_args + ["--mode", "apply"])
    return {
        "api_version": "infra.jeremiealcaraz.com/lxc-host-plan/v1",
        "classification": "durable",
        "read_only": True,
        "host": args.host,
        "workload": args.workload,
        "runtime": args.runtime,
        "code_source": args.code_source,
        "environment": args.environment,
        "placement": {
            "hypervisor": args.hypervisor,
            "ctid": ctid,
            "storage": "local-zfs",
            "os_template": args.os_template,
        },
        "resources": {
            "cores": args.cores,
            "memory_mb": args.memory_mb,
            "swap_mb": args.swap_mb,
            "disk_gb": args.disk_gb,
        },
        "lxc": {
            "unprivileged": True,
            "nesting": True,
            "tun": True,
            "bridge": "vmbr0",
            "ipv4": "dhcp",
            "onboot": onboot,
            "protection": protection,
        },
        "port": args.port,
        "backup": {"required": True, "configured": False},
        "secrets": {"provider": "none", "values_generated": False},
        "commands": {
            "scaffold_dry_run": dry_run,
            "scaffold_repository_apply": repository_apply,
            "validate": [
                "just inventory-schema-check",
                "just host-skeleton-check",
                "just inventory-validate --strict",
                "just secret-layout-test",
            ],
            "runtime_after_commit_and_approval": f"LXC_TAILSCALE_AUTHKEY_FILE=/path/to/local/key just host-provision {args.host} apply",
        },
        "approval_boundaries": [
            "commit and push repository declaration before runtime provisioning",
            "obtain explicit approval before host-provision apply",
            "publish Tailscale VIP, public routes and Notion separately",
        ],
        "external_checks": {
            "git": "checked",
            "proxmox": "checked",
            "tailscale": "checked",
            "notion": "checked" if notion else "not-provided; skill must query read-only before repository apply",
            "os_template": template_state,
        },
    }


def render(plan: dict[str, Any]) -> str:
    commands = plan["commands"]
    lines = [
        "Durable Daisy LXC host plan",
        f"  host:        {plan['host']}",
        f"  workload:    {plan['workload']} ({plan['runtime']}, code_source={plan['code_source']})",
        f"  target:      {plan['placement']['hypervisor']} / CT {plan['placement']['ctid']}",
        f"  source:      {plan['placement']['os_template']} ({plan['external_checks']['os_template']})",
        f"  resources:   {plan['resources']['cores']} cores, {plan['resources']['memory_mb']} MiB RAM, {plan['resources']['disk_gb']} GiB disk",
        f"  policy:      onboot={bool_text(plan['lxc']['onboot'])} protection={bool_text(plan['lxc']['protection'])}",
        "",
        "Repository dry-run:",
        f"  {commands['scaffold_dry_run']}",
        "",
        "Repository apply after review:",
        f"  {commands['scaffold_repository_apply']}",
        "",
        "Runtime command (DO NOT RUN before commit/push and explicit approval):",
        f"  {commands['runtime_after_commit_and_approval']}",
        "",
        "No Proxmox, Tailscale, Notion, service, secret or data mutation was performed.",
    ]
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", required=True)
    parser.add_argument("--workload", required=True)
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--ctid", type=int)
    parser.add_argument("--hypervisor", default="daisy")
    parser.add_argument("--environment", choices=("production", "development", "lab", "sandbox", "personal"), default="production")
    parser.add_argument("--runtime", choices=sorted(RUNTIMES), default="native-systemd")
    parser.add_argument("--code-source", choices=sorted(CODE_SOURCES), default="remote")
    parser.add_argument("--cores", type=int, default=1)
    parser.add_argument("--memory-mb", type=int, default=1024)
    parser.add_argument("--swap-mb", type=int, default=512)
    parser.add_argument("--disk-gb", type=int, default=16)
    parser.add_argument("--onboot", choices=("auto", "true", "false"), default="auto")
    parser.add_argument("--protection", choices=("true", "false"), default="false")
    parser.add_argument("--os-template", default=DEFAULT_TEMPLATE)
    parser.add_argument("--live", action="store_true")
    parser.add_argument("--proxmox-file", type=Path)
    parser.add_argument("--tailscale-file", type=Path)
    parser.add_argument("--notion-file", type=Path)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[3])
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()

    for value, label in ((args.host, "host"), (args.workload, "workload"), (args.hypervisor, "hypervisor")):
        if not NAME_RE.fullmatch(value):
            print(f"invalid {label}: {value}", file=sys.stderr)
            return 2
    if not 1 <= args.port <= 65535 or min(args.cores, args.memory_mb, args.disk_gb) < 1 or args.swap_mb < 0:
        print("invalid port or resource value", file=sys.stderr)
        return 2
    if args.ctid is not None and args.ctid < 100:
        print("CTID must be >= 100", file=sys.stderr)
        return 2

    try:
        if args.live:
            proxmox, tailscale = collect_live(args.hypervisor)
        else:
            proxmox = load_json(args.proxmox_file, "--proxmox-file")
            tailscale = load_json(args.tailscale_file, "--tailscale-file")
        notion = json.loads(args.notion_file.read_text()) if args.notion_file else {}
        plan = build_plan(args, args.root.resolve(), proxmox, tailscale, notion)
        print(json.dumps(plan, indent=2, sort_keys=True) if args.json else render(plan))
    except (OSError, ValueError, subprocess.CalledProcessError, json.JSONDecodeError) as error:
        print(f"durable LXC plan failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

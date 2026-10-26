#!/usr/bin/env python3
"""Compare inventory declarations with Proxmox and Tailscale using read-only sources."""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

PROXMOX_KINDS = {"proxmox-qemu", "proxmox-lxc", "template"}
ABSENT_LIFECYCLES = {"retired", "missing"}


def load_yaml(path: Path) -> dict[str, Any]:
    result = subprocess.run(["yq", "-o=json", str(path)], check=True, capture_output=True, text=True)
    value = json.loads(result.stdout)
    if not isinstance(value, dict):
        raise ValueError(f"YAML document is not a mapping: {path}")
    return value


def load_inventories(root: Path) -> list[dict[str, Any]]:
    return [load_yaml(path) for path in sorted((root / "hosts").glob("*/inventory.yaml"))]


def run_json(command: list[str]) -> Any:
    result = subprocess.run(command, check=True, capture_output=True, text=True)
    return json.loads(result.stdout)


def collect_proxmox(read_node: str) -> dict[str, Any]:
    resources = run_json(
        ["ssh", "-o", "BatchMode=yes", f"root@{read_node}", "pvesh", "get", "/cluster/resources", "--output-format=json"]
    )
    configs: dict[str, Any] = {}
    for resource in resources:
        guest_type = resource.get("type")
        if guest_type not in {"qemu", "lxc"}:
            continue
        node = resource["node"]
        vmid = resource["vmid"]
        key = f"{node}/{guest_type}/{vmid}"
        configs[key] = run_json(
            [
                "ssh",
                "-o",
                "BatchMode=yes",
                f"root@{node}",
                "pvesh",
                "get",
                f"/nodes/{node}/{guest_type}/{vmid}/config",
                "--output-format=json",
            ]
        )
    return {"resources": resources, "configs": configs}


def collect_tailscale() -> dict[str, Any]:
    return run_json(["tailscale", "status", "--json"])


def option_map(value: object) -> tuple[str, dict[str, str]]:
    text = str(value or "")
    parts = text.split(",") if text else []
    head = parts[0] if parts else ""
    options: dict[str, str] = {}
    for part in parts[1:]:
        if "=" in part:
            key, item = part.split("=", 1)
            options[key] = item
    return head, options


def disk_size_gib(value: object) -> int | None:
    match = re.search(r"(?:^|,)size=(\d+)([KMGT])(?:,|$)", str(value or ""))
    if not match:
        return None
    number = int(match.group(1))
    unit = match.group(2)
    factors = {"K": 1 / (1024 * 1024), "M": 1 / 1024, "G": 1, "T": 1024}
    return int(number * factors[unit])


def bool_value(value: object, default: bool = False) -> bool:
    if value is None:
        return default
    return str(value).lower() in {"1", "true", "yes", "on"}


def tun_present(config: dict[str, Any]) -> bool:
    if "/dev/net/tun" in str(config.get("dev0", "")):
        return True
    for item in config.get("lxc") or []:
        if "/dev/net/tun" in str(item):
            return True
    return False


def tailscale_devices(status: dict[str, Any]) -> list[dict[str, Any]]:
    devices: list[dict[str, Any]] = []
    if isinstance(status.get("Self"), dict):
        devices.append(status["Self"])
    peer = status.get("Peer") or {}
    if isinstance(peer, dict):
        devices.extend(value for value in peer.values() if isinstance(value, dict))
    return devices


def exception_for(exceptions: list[dict[str, Any]], host: str, check: str, actual: object) -> dict[str, Any] | None:
    for exception in exceptions:
        if exception.get("host") != host or exception.get("check") != check:
            continue
        if "actual" in exception and exception.get("actual") != actual:
            continue
        return exception
    return None


def reconcile(
    inventories: list[dict[str, Any]],
    proxmox: dict[str, Any],
    tailscale: dict[str, Any],
    exceptions: list[dict[str, Any]],
    observed_at: str,
) -> dict[str, Any]:
    findings: list[dict[str, Any]] = []

    def add(host: str, check: str, status: str, expected: object, actual: object, detail: str) -> None:
        exception = exception_for(exceptions, host, check, actual) if status in {"DRIFT", "FAIL"} else None
        item = {
            "host": host,
            "check": check,
            "status": "ALLOWLISTED" if exception else status,
            "expected": expected,
            "actual": actual,
            "detail": detail,
        }
        if exception:
            item["exception"] = {
                "reason": exception["reason"],
                "issue": exception.get("issue"),
            }
        findings.append(item)

    resources = proxmox.get("resources") or []
    configs = proxmox.get("configs") or {}
    resource_by_key = {
        f"{item.get('node')}/{item.get('type')}/{item.get('vmid')}": item
        for item in resources
        if item.get("type") in {"qemu", "lxc"}
    }
    declared_keys: set[str] = set()
    node_names = {item.get("node") for item in resources if item.get("type") == "node"}

    devices = tailscale_devices(tailscale)
    devices_by_name: dict[str, dict[str, Any]] = {}
    for device in devices:
        hostname = str(device.get("HostName") or "").lower()
        dns_name = str(device.get("DNSName") or "").rstrip(".").lower()
        if hostname:
            devices_by_name[hostname] = device
        if dns_name:
            devices_by_name[dns_name] = device
            devices_by_name[dns_name.split(".", 1)[0]] = device

    for inventory in inventories:
        host = inventory["metadata"]["name"]
        kind = inventory["kind"]
        lifecycle = inventory["metadata"]["lifecycle"]
        spec = inventory["spec"]
        placement = spec.get("placement") or {}

        if kind == "proxmox-node":
            present = host in node_names
            add(host, "proxmox.node", "OK" if present else "FAIL", True, present, "Proxmox node membership")

        if kind in PROXMOX_KINDS and placement.get("platform") == "proxmox":
            if kind == "proxmox-lxc" or (kind == "template" and placement.get("guest_type") == "lxc"):
                guest_type = "lxc"
                vmid = placement.get("ctid")
            else:
                guest_type = "qemu"
                vmid = placement.get("vmid")
            node = placement.get("hypervisor")
            key = f"{node}/{guest_type}/{vmid}"
            declared_keys.add(key)
            resource = resource_by_key.get(key)
            if lifecycle in ABSENT_LIFECYCLES:
                add(host, "proxmox.presence", "DRIFT" if resource else "OK", False, bool(resource), f"lifecycle={lifecycle}")
            elif not resource:
                add(host, "proxmox.presence", "FAIL", True, False, f"missing {key}")
            else:
                add(host, "proxmox.presence", "OK", True, True, key)
                actual_name = resource.get("name")
                add(host, "proxmox.name", "OK" if actual_name == host else "DRIFT", host, actual_name, key)
                expected_template = kind == "template"
                actual_template = bool_value(resource.get("template"))
                add(host, "proxmox.template", "OK" if expected_template == actual_template else "DRIFT", expected_template, actual_template, key)
                config = configs.get(key) or {}
                desired_resources = spec.get("resources") or {}
                for field, config_field in (("cores", "cores"), ("memory_mb", "memory")):
                    if field in desired_resources:
                        actual = config.get(config_field)
                        try:
                            actual = int(actual)
                        except (TypeError, ValueError):
                            pass
                        expected = desired_resources[field]
                        add(host, f"proxmox.resources.{field}", "OK" if actual == expected else "DRIFT", expected, actual, key)
                disk_field = "rootfs" if guest_type == "lxc" else "scsi0"
                if "disk_gb" in desired_resources:
                    actual_disk = disk_size_gib(config.get(disk_field))
                    expected_disk = desired_resources["disk_gb"]
                    add(host, "proxmox.resources.disk_gb", "OK" if actual_disk == expected_disk else "DRIFT", expected_disk, actual_disk, disk_field)

                if guest_type == "qemu" and "onboot" in (spec.get("qemu") or {}):
                    expected = spec["qemu"]["onboot"]
                    actual = bool_value(config.get("onboot"), False)
                    add(host, "qemu.onboot", "OK" if expected == actual else "DRIFT", expected, actual, key)

                if guest_type == "lxc":
                    lxc = spec.get("lxc")
                    actual_unprivileged = bool_value(config.get("unprivileged"))
                    _, feature_options = option_map("x," + str(config.get("features") or ""))
                    actual_nesting = bool_value(feature_options.get("nesting"))
                    actual_tun = tun_present(config)
                    _, net_options = option_map(config.get("net0"))
                    actual_critical = {
                        "unprivileged": actual_unprivileged,
                        "nesting": actual_nesting,
                        "tun": actual_tun,
                        "bridge": net_options.get("bridge"),
                        "ipv4": net_options.get("ip"),
                        "onboot": bool_value(config.get("onboot"), False),
                        "protection": bool_value(config.get("protection"), False),
                        "status": resource.get("status"),
                    }
                    if not isinstance(lxc, dict):
                        for field, actual in actual_critical.items():
                            add(host, f"lxc.{field}", "OBSERVED", None, actual, "critical live setting is not modeled for this template")
                    else:
                        expected_unprivileged = bool(lxc.get("unprivileged"))
                        add(host, "lxc.unprivileged", "OK" if expected_unprivileged == actual_unprivileged else "DRIFT", expected_unprivileged, actual_unprivileged, key)

                        expected_nesting = bool((lxc.get("features") or {}).get("nesting"))
                        add(host, "lxc.features.nesting", "OK" if expected_nesting == actual_nesting else "DRIFT", expected_nesting, actual_nesting, key)

                        expected_tun = bool((lxc.get("devices") or {}).get("tun"))
                        add(host, "lxc.devices.tun", "OK" if expected_tun == actual_tun else "DRIFT", expected_tun, actual_tun, key)

                        expected_network = lxc.get("network") or {}
                        for field, option in (("bridge", "bridge"), ("ipv4", "ip")):
                            expected = expected_network.get(field)
                            actual = net_options.get(option)
                            if expected is not None:
                                add(host, f"lxc.network.{field}", "OK" if expected == actual else "DRIFT", expected, actual, key)

                        for field in ("onboot", "protection"):
                            expected = bool(lxc.get(field, False))
                            actual = bool_value(config.get(field), False)
                            add(host, f"lxc.{field}", "OK" if expected == actual else "DRIFT", expected, actual, key)

                        expected_state = lxc.get("expected_state", "running")
                        actual_state = resource.get("status")
                        add(host, "lxc.expected_state", "OK" if expected_state == actual_state else "DRIFT", expected_state, actual_state, key)
                    add(host, "lxc.config_digest", "OBSERVED", None, config.get("digest"), "observed value is not desired state")

        identity = spec.get("identity") or {}
        expected_tail_name = identity.get("tailscale_name")
        if expected_tail_name:
            device = devices_by_name.get(str(expected_tail_name).lower())
            expected_present = lifecycle not in ABSENT_LIFECYCLES
            if expected_present and not device:
                add(host, "tailscale.identity", "DRIFT", expected_tail_name, None, "expected tailnet identity is absent")
            elif not expected_present and device:
                add(host, "tailscale.identity", "DRIFT", None, device.get("HostName"), f"lifecycle={lifecycle}")
            else:
                add(host, "tailscale.identity", "OK", expected_tail_name if expected_present else None, device.get("HostName") if device else None, f"lifecycle={lifecycle}")
            expected_dns = identity.get("tailscale_dns")
            if device and expected_dns:
                actual_dns = str(device.get("DNSName") or "").rstrip(".")
                add(host, "tailscale.dns", "OK" if expected_dns == actual_dns else "DRIFT", expected_dns, actual_dns, expected_tail_name)

    for key, resource in sorted(resource_by_key.items()):
        if key not in declared_keys:
            add(str(resource.get("name") or key), "proxmox.unknown_guest", "FAIL", "declared inventory", key, "live guest has no first-class inventory")

    findings.sort(key=lambda item: (item["host"], item["check"], item["status"]))
    counts = Counter(item["status"] for item in findings)
    return {
        "api_version": "infra.jeremiealcaraz.com/fleet-reconciliation/v1",
        "observed_at": observed_at,
        "read_only": True,
        "summary": {status: counts.get(status, 0) for status in ("OK", "DRIFT", "OBSERVED", "ALLOWLISTED", "FAIL")},
        "findings": findings,
    }


def render_markdown(report: dict[str, Any]) -> str:
    summary = report["summary"]
    lines = [
        "# Fleet reconciliation",
        "",
        f"Observed at: `{report['observed_at']}`",
        "",
        f"- OK: **{summary['OK']}**",
        f"- Drift: **{summary['DRIFT']}**",
        f"- Observed/unsupported: **{summary['OBSERVED']}**",
        f"- Allow-listed: **{summary['ALLOWLISTED']}**",
        f"- Fail: **{summary['FAIL']}**",
        "",
        "## Findings requiring attention",
        "",
        "| Status | Host | Check | Expected | Actual | Detail |",
        "| --- | --- | --- | --- | --- | --- |",
    ]
    attention = [item for item in report["findings"] if item["status"] != "OK"]
    for item in attention:
        detail = item["detail"]
        if item.get("exception"):
            issue = item["exception"].get("issue") or "tracked exception"
            detail += f"; {item['exception']['reason']} ({issue})"
        expected = json.dumps(item["expected"], ensure_ascii=False)
        actual = json.dumps(item["actual"], ensure_ascii=False)
        lines.append(f"| {item['status']} | {item['host']} | `{item['check']}` | `{expected}` | `{actual}` | {detail} |")
    if not attention:
        lines.append("| OK | — | — | — | — | No drift detected |")
    lines.append("")
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--live", action="store_true")
    parser.add_argument("--proxmox-file", type=Path)
    parser.add_argument("--tailscale-file", type=Path)
    parser.add_argument("--exceptions", type=Path)
    parser.add_argument("--output-dir", type=Path)
    parser.add_argument("--observed-at")
    parser.add_argument("--fail-on", choices=("none", "fail", "drift"), default="none")
    args = parser.parse_args()
    root = args.root.resolve()
    exceptions_path = args.exceptions or root / "scripts/inventory/reconciliation-exceptions.json"
    output_dir = args.output_dir or Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state")) / "infra/fleet-reconciliation"
    try:
        if args.live:
            proxmox = collect_proxmox(os.environ.get("PROXMOX_READ_NODE", "crocus"))
            tailscale = collect_tailscale()
        else:
            if not args.proxmox_file or not args.tailscale_file:
                raise ValueError("use --live or provide --proxmox-file and --tailscale-file")
            proxmox = json.loads(args.proxmox_file.read_text())
            tailscale = json.loads(args.tailscale_file.read_text())
        exceptions_doc = load_yaml(exceptions_path) if exceptions_path.exists() else {"exceptions": []}
        observed_at = args.observed_at or datetime.now(timezone.utc).replace(microsecond=0).isoformat()
        report = reconcile(load_inventories(root), proxmox, tailscale, exceptions_doc.get("exceptions") or [], observed_at)
        output_dir.mkdir(parents=True, exist_ok=True)
        (output_dir / "report.json").write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")
        (output_dir / "report.md").write_text(render_markdown(report))
        print(render_markdown(report))
        if args.fail_on == "fail" and report["summary"]["FAIL"]:
            return 1
        if args.fail_on == "drift" and (report["summary"]["FAIL"] or report["summary"]["DRIFT"]):
            return 1
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError, json.JSONDecodeError) as error:
        print(f"fleet reconciliation failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

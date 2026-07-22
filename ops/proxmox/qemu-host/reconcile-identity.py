#!/usr/bin/env python3
"""Reconcile one reviewed QEMU identity without changing its hardware or disks."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import shlex
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

ALLOWED_HOST = "snowdrop"
ALLOWED_NODE = "crocus"
ALLOWED_VMID = 111
MUTABLE_CONFIG_KEYS = {"digest", "name", "tags"}


def run(command: list[str], *, check: bool = True) -> subprocess.CompletedProcess[str]:
    return subprocess.run(command, check=check, capture_output=True, text=True)


def load_yaml(path: Path) -> dict[str, Any]:
    value = json.loads(run(["yq", "-o=json", str(path)]).stdout)
    if not isinstance(value, dict):
        raise ValueError(f"inventory is not a mapping: {path}")
    return value


def sha256_text(value: str) -> str:
    return hashlib.sha256(value.encode()).hexdigest()


def tags_from_config(value: object) -> list[str]:
    return sorted(part for part in str(value or "").split(";") if part)


def normalize_config(config: dict[str, Any]) -> dict[str, Any]:
    return {key: value for key, value in config.items() if key not in MUTABLE_CONFIG_KEYS}


def cloud_hostname(user_data: str) -> str | None:
    for line in user_data.splitlines():
        key, separator, value = line.partition(":")
        if separator and key.strip() == "hostname":
            return value.strip().strip("'\"")
    return None


def guest_hostname(value: Any) -> str | None:
    if isinstance(value, dict):
        for key in ("host-name", "hostname"):
            if key in value:
                return str(value[key])
        for nested in value.values():
            found = guest_hostname(nested)
            if found:
                return found
    if isinstance(value, list):
        for nested in value:
            found = guest_hostname(nested)
            if found:
                return found
    return None


class LiveBackend:
    def __init__(self, node: str, vmid: int):
        self.node = node
        self.vmid = vmid

    def _ssh(self, *command: str, check: bool = True) -> subprocess.CompletedProcess[str]:
        remote_command = " ".join(shlex.quote(value) for value in command)
        return run(["ssh", "-o", "BatchMode=yes", f"root@{self.node}", remote_command], check=check)

    def _json(self, endpoint: str) -> dict[str, Any]:
        return json.loads(self._ssh("pvesh", "get", endpoint, "--output-format=json").stdout)

    def config(self) -> dict[str, Any]:
        return self._json(f"/nodes/{self.node}/qemu/{self.vmid}/config")

    def status(self) -> dict[str, Any]:
        return self._json(f"/nodes/{self.node}/qemu/{self.vmid}/status/current")

    def cloudinit(self, kind: str) -> str:
        return self._ssh("qm", "cloudinit", "dump", str(self.vmid), kind).stdout

    def set_identity(self, name: str, tags: list[str]) -> None:
        self._ssh("qm", "set", str(self.vmid), "--name", name, "--tags", ";".join(tags))

    def start(self) -> None:
        self._ssh("qm", "start", str(self.vmid))

    def agent_ping(self) -> bool:
        return self._ssh("qm", "guest", "cmd", str(self.vmid), "ping", check=False).returncode == 0

    def agent_hostname(self) -> str | None:
        result = self._ssh("qm", "guest", "cmd", str(self.vmid), "get-host-name")
        try:
            return guest_hostname(json.loads(result.stdout))
        except json.JSONDecodeError:
            return result.stdout.strip() or None

    def set_guest_hostname(self, name: str) -> None:
        self._ssh("qm", "guest", "exec", str(self.vmid), "--", "hostnamectl", "set-hostname", name)

    def shutdown(self) -> None:
        self._ssh("qm", "shutdown", str(self.vmid), "--timeout", "120")


class FixtureBackend:
    def __init__(self, path: Path):
        self.path = path
        self.data = json.loads(path.read_text())

    def _save(self) -> None:
        self.path.write_text(json.dumps(self.data, indent=2, sort_keys=True) + "\n")

    def config(self) -> dict[str, Any]:
        return dict(self.data["config"])

    def status(self) -> dict[str, Any]:
        return dict(self.data["status"])

    def cloudinit(self, kind: str) -> str:
        return str(self.data["cloudinit"][kind])

    def set_identity(self, name: str, tags: list[str]) -> None:
        self.data["config"]["name"] = name
        self.data["config"]["tags"] = ";".join(tags)
        self.data["config"]["digest"] = "fixture-after"
        self.data["cloudinit"]["user"] = f"hostname: {name}\nfqdn: {name}\n"
        self.data["set_calls"] = int(self.data.get("set_calls", 0)) + 1
        self._save()

    def start(self) -> None:
        self.data["status"] = {"status": "running", "qmpstatus": "running", "uptime": 1}
        self.data["start_calls"] = int(self.data.get("start_calls", 0)) + 1
        self._save()

    def agent_ping(self) -> bool:
        return True

    def agent_hostname(self) -> str | None:
        return str(self.data.get("guest_hostname"))

    def set_guest_hostname(self, name: str) -> None:
        self.data["guest_hostname"] = name
        self.data["guest_set_calls"] = int(self.data.get("guest_set_calls", 0)) + 1
        self._save()

    def shutdown(self) -> None:
        self.data["status"] = {"status": "stopped", "qmpstatus": "stopped", "uptime": 0}
        self.data["shutdown_calls"] = int(self.data.get("shutdown_calls", 0)) + 1
        self._save()


def sanitized_config(config: dict[str, Any]) -> dict[str, Any]:
    result = dict(config)
    for key in ("sshkeys", "cipassword"):
        if key in result:
            value = str(result[key])
            result[key] = {"sha256": sha256_text(value), "length": len(value)}
    return result


def evidence_document(host: str, node: str, vmid: int, config: dict[str, Any], status: dict[str, Any], cloud: dict[str, str]) -> dict[str, Any]:
    return {
        "api_version": "infra.jeremiealcaraz.com/qemu-identity-evidence/v1",
        "host": host,
        "node": node,
        "vmid": vmid,
        "captured_at": datetime.now(timezone.utc).replace(microsecond=0).isoformat(),
        "before": {
            "config": sanitized_config(config),
            "config_sha256": sha256_text(json.dumps(config, sort_keys=True, separators=(",", ":"))),
            "status": status,
            "name": config.get("name"),
            "tags": tags_from_config(config.get("tags")),
            "cloudinit": {
                kind: {"sha256": sha256_text(value), "hostname": cloud_hostname(value) if kind == "user" else None}
                for kind, value in cloud.items()
            },
        },
    }


def write_evidence(directory: Path, document: dict[str, Any], suffix: str = "before") -> Path:
    directory.mkdir(parents=True, exist_ok=True)
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    base = f"{stamp}-{document['host']}-vm{document['vmid']}-{suffix}"
    path = directory / f"{base}.json"
    counter = 1
    while path.exists():
        path = directory / f"{base}-{counter}.json"
        counter += 1
    temporary = directory / f".{path.name}.tmp-{os.getpid()}"
    temporary.write_text(json.dumps(document, indent=2, sort_keys=True) + "\n")
    temporary.chmod(0o600)
    os.replace(temporary, path)
    return path


def require_stopped(status: dict[str, Any]) -> None:
    if status.get("lock"):
        raise ValueError(f"VM is locked: {status['lock']}")
    if status.get("status") != "stopped" or status.get("qmpstatus", "stopped") != "stopped":
        raise ValueError(f"VM must be stopped: status={status.get('status')} qmpstatus={status.get('qmpstatus')}")


def wait_for(backend: LiveBackend | FixtureBackend, wanted: str, timeout: int = 180) -> dict[str, Any]:
    deadline = time.monotonic() + timeout
    last: dict[str, Any] = {}
    while time.monotonic() < deadline:
        last = backend.status()
        if last.get("status") == wanted:
            return last
        time.sleep(2)
    raise ValueError(f"timed out waiting for VM status {wanted}; last={last.get('status')}")


def wait_for_agent(backend: LiveBackend | FixtureBackend, timeout: int = 180) -> None:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if backend.agent_ping():
            return
        time.sleep(3)
    raise ValueError("timed out waiting for QEMU Guest Agent")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", required=True)
    parser.add_argument("mode", choices=("dry-run", "check", "apply", "rollback", "apply-guest", "verify-boot"), nargs="?", default="dry-run")
    parser.add_argument("--confirm")
    parser.add_argument("--evidence", type=Path)
    parser.add_argument("--evidence-dir", type=Path)
    parser.add_argument("--fixture-state", type=Path)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[3])
    args = parser.parse_args()

    try:
        if args.host != ALLOWED_HOST:
            raise ValueError(f"host is outside the reviewed identity scope: {args.host}")
        root = args.root.resolve()
        inventory = load_yaml(root / "hosts" / args.host / "inventory.yaml")
        metadata = inventory.get("metadata") or {}
        spec = inventory.get("spec") or {}
        placement = spec.get("placement") or {}
        identity = spec.get("identity") or {}
        if inventory.get("kind") != "proxmox-qemu" or metadata.get("environment") != "sandbox":
            raise ValueError("inventory is not the reviewed sandbox proxmox-qemu")
        if placement.get("hypervisor") != ALLOWED_NODE or int(placement.get("vmid", -1)) != ALLOWED_VMID:
            raise ValueError("inventory target is not Crocus VMID 111")
        desired_name = str(metadata.get("name"))
        desired_tags = sorted(str(value) for value in metadata.get("tags") or [])
        legacy_names = {str(value) for value in metadata.get("legacy_names") or []}
        if desired_name != ALLOWED_HOST or identity.get("hostname") != ALLOWED_HOST:
            raise ValueError("inventory canonical name and hostname must both be snowdrop")

        print(f"QEMU identity plan: {args.host} ({ALLOWED_NODE} VMID {ALLOWED_VMID})")
        print(f"  desired name={desired_name} tags={';'.join(desired_tags)}")
        print("  immutable scope: VMID, disks, MAC, UUID, VM generation, SSH keys, resources and network")
        if args.mode == "dry-run":
            print("DRY RUN: no SSH, Proxmox, guest, Tailscale, Notion or data mutation was performed.")
            return 0

        backend: LiveBackend | FixtureBackend = FixtureBackend(args.fixture_state) if args.fixture_state else LiveBackend(ALLOWED_NODE, ALLOWED_VMID)
        before_config = backend.config()
        before_status = backend.status()
        before_cloud = {kind: backend.cloudinit(kind) for kind in ("user", "network", "meta")}
        require_stopped(before_status)
        actual_name = str(before_config.get("name") or "")
        actual_tags = tags_from_config(before_config.get("tags"))
        desired = actual_name == desired_name and actual_tags == desired_tags and cloud_hostname(before_cloud["user"]) == desired_name

        if args.mode == "check":
            if not desired:
                raise ValueError(
                    f"identity drift: name={actual_name} tags={actual_tags} cloud_hostname={cloud_hostname(before_cloud['user'])}"
                )
            print(f"QEMU identity OK: {args.host}")
            return 0

        evidence_dir = args.evidence_dir or Path.home() / ".local/state/infra/qemu-identity"
        if args.mode in {"apply-guest", "verify-boot"}:
            confirmation = f"guest:{args.host}:{ALLOWED_VMID}" if args.mode == "apply-guest" else f"boot:{args.host}:{ALLOWED_VMID}"
            if args.confirm != confirmation:
                raise ValueError(f"{args.mode} requires --confirm {confirmation}")
            if not desired:
                raise ValueError("identity must be converged before guest boot work")
            document = evidence_document(args.host, ALLOWED_NODE, ALLOWED_VMID, before_config, before_status, before_cloud)
            evidence_path = write_evidence(evidence_dir, document, "pre-boot")
            print(f"  evidence: {evidence_path}")
            started = False
            try:
                backend.start()
                started = True
                wait_for(backend, "running")
                wait_for_agent(backend)
                hostname = backend.agent_hostname()
                if args.mode == "apply-guest" and hostname != desired_name:
                    print(f"  guest hostname drift: actual={hostname} expected={desired_name}; applying hostnamectl only")
                    backend.set_guest_hostname(desired_name)
                    hostname = backend.agent_hostname()
                if hostname != desired_name:
                    raise ValueError(f"guest hostname mismatch: actual={hostname} expected={desired_name}")
                print(f"  guest hostname verified: {hostname}")
            finally:
                if started:
                    backend.shutdown()
                    wait_for(backend, "stopped")
            print(f"{args.mode} passed and VM returned to stopped: {args.host}")
            return 0

        if args.mode == "rollback":
            if args.confirm != f"rollback:{args.host}:{ALLOWED_VMID}":
                raise ValueError(f"rollback requires --confirm rollback:{args.host}:{ALLOWED_VMID}")
            if not args.evidence:
                raise ValueError("rollback requires --evidence FILE")
            evidence = json.loads(args.evidence.read_text())
            if evidence.get("host") != args.host or evidence.get("node") != ALLOWED_NODE or int(evidence.get("vmid", -1)) != ALLOWED_VMID:
                raise ValueError("rollback evidence identity does not match the target")
            target_name = str(evidence["before"]["name"])
            target_tags = sorted(str(value) for value in evidence["before"]["tags"])
            if target_name not in legacy_names | {desired_name}:
                raise ValueError(f"rollback name is not reviewed: {target_name}")
        else:
            if args.confirm != f"{args.host}:{ALLOWED_VMID}":
                raise ValueError(f"apply requires --confirm {args.host}:{ALLOWED_VMID}")
            if actual_name not in legacy_names | {desired_name}:
                raise ValueError(f"unexpected current VM name: {actual_name}")
            target_name = desired_name
            target_tags = desired_tags

        document = evidence_document(args.host, ALLOWED_NODE, ALLOWED_VMID, before_config, before_status, before_cloud)
        evidence_path = write_evidence(evidence_dir, document)
        print(f"  evidence: {evidence_path}")
        print(f"  evidence sha256: {hashlib.sha256(evidence_path.read_bytes()).hexdigest()}")

        if actual_name != target_name or actual_tags != target_tags:
            backend.set_identity(target_name, target_tags)
        else:
            print("  already converged; no qm set call required")

        after_config = backend.config()
        after_status = backend.status()
        after_cloud = {kind: backend.cloudinit(kind) for kind in ("user", "network", "meta")}
        require_stopped(after_status)
        if str(after_config.get("name")) != target_name or tags_from_config(after_config.get("tags")) != target_tags:
            raise ValueError("post-apply name or tags do not match the target")
        if normalize_config(before_config) != normalize_config(after_config):
            raise ValueError("configuration outside name/tags changed")
        if cloud_hostname(after_cloud["user"]) != target_name:
            raise ValueError(f"cloud-init hostname did not converge to {target_name}")
        if before_cloud["network"] != after_cloud["network"]:
            raise ValueError("cloud-init network data changed")

        rollback = (
            f"{Path(__file__).name} --host {args.host} rollback --evidence {evidence_path} "
            f"--confirm rollback:{args.host}:{ALLOWED_VMID}"
        )
        print(f"QEMU identity converged: {args.host} name={target_name} tags={';'.join(target_tags)}")
        print(f"Rollback command: {rollback}")
    except subprocess.CalledProcessError as error:
        detail = (error.stderr or "").strip()
        suffix = f": {detail}" if detail else ""
        print(f"QEMU identity failed: command exited {error.returncode}{suffix}", file=sys.stderr)
        return 1
    except (OSError, ValueError, KeyError, json.JSONDecodeError) as error:
        print(f"QEMU identity failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

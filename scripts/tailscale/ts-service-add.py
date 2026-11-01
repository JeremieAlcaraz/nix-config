#!/usr/bin/env python3
import argparse
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SERVICES_FILE = ROOT / "ops/tailscale/services.json"
POLICY_SYNC = ROOT / "scripts/tailscale/ts-policy-sync.py"
SERVE_HOST = ROOT / "scripts/tailscale/ts-serve-on-host.sh"
SERVICE_ENSURE = ROOT / "scripts/tailscale/ts-service-ensure.py"


def run(cmd: list[str]):
    print("+", " ".join(cmd))
    subprocess.run(cmd, check=True)


def load_services() -> dict:
    if not SERVICES_FILE.exists():
        return {"services": []}
    return json.loads(SERVICES_FILE.read_text())


def save_services(payload: dict):
    SERVICES_FILE.parent.mkdir(parents=True, exist_ok=True)
    SERVICES_FILE.write_text(json.dumps(payload, indent=2) + "\n")


def clear_removed_service_tombstone(payload: dict, name: str) -> bool:
    removed = payload.get("removedServices", [])
    if not isinstance(removed, list):
        return False

    next_removed = [s for s in removed if str(s).replace("svc:", "") != name]
    if next_removed == removed:
        return False

    if next_removed:
        payload["removedServices"] = next_removed
    else:
        payload.pop("removedServices", None)
    return True


def upsert_service(payload: dict, name: str, host: str, port: int, tag: str, mode: str, transport: str) -> bool:
    services = payload.setdefault("services", [])
    changed = clear_removed_service_tombstone(payload, name)
    for svc in services:
        if svc.get("name") == name:
            desired = {
                "name": name,
                "host": host,
                "port": port,
                "autoApproveTag": tag,
            }
            if mode != "http":
                desired["mode"] = mode
            if transport != "ssh":
                desired["transport"] = transport
            # Access policy is declarative inventory, not a CLI default. Preserve
            # an explicit least-privilege boundary during routine republishing.
            if "accessSources" in svc:
                desired["accessSources"] = svc["accessSources"]
            if svc != desired:
                svc.clear()
                svc.update(desired)
                changed = True
            return changed

    entry = {
        "name": name,
        "host": host,
        "port": port,
        "autoApproveTag": tag,
    }
    if mode != "http":
        entry["mode"] = mode
    if transport != "ssh":
        entry["transport"] = transport
    services.append(entry)
    return True


def main():
    parser = argparse.ArgumentParser(description="Add/update a Tailscale service and publish it")
    parser.add_argument("service", help="service name, without svc: prefix")
    parser.add_argument("host", help="SSH host where tailscale serve should run")
    parser.add_argument("port", help="local port, or absolute Unix socket path in unix mode")
    parser.add_argument("--tag", default="tag:newmachine", help="auto-approver tag")
    parser.add_argument(
        "--mode",
        choices=["http", "https-insecure", "tls-terminated-tcp", "tcp", "unix"],
        default="http",
        help="tailscale serve backend mode",
    )
    parser.add_argument(
        "--transport",
        choices=["ssh", "tailscale-ssh"],
        default="ssh",
        help="remote shell transport used to configure Tailscale Serve",
    )
    parser.add_argument("--no-apply", action="store_true", help="do not push ACL policy")
    args = parser.parse_args()

    if args.mode == "unix":
        if not args.port.startswith("/run/") or any(c in args.port for c in "\n\r\t ;|$`"):
            parser.error("Unix socket must be a safe absolute path under /run")
    else:
        args.port = int(args.port)
        if not 1 <= args.port <= 65535:
            parser.error("invalid port")
    service = args.service.replace("svc:", "")

    payload = load_services()
    changed = upsert_service(payload, service, args.host, args.port, args.tag, args.mode, args.transport)
    if changed:
        save_services(payload)
        print(f"Updated {SERVICES_FILE} with service '{service}'")
    else:
        print(f"Service '{service}' already up to date in {SERVICES_FILE}")

    cmd = [str(POLICY_SYNC), "--service", service]
    if not args.no_apply:
        cmd.append("--apply")
    run(cmd)

    ensure_cmd = [str(SERVICE_ENSURE), service, "443"]
    run(ensure_cmd)

    run([str(SERVE_HOST), args.host, service, str(args.port), args.mode, args.transport])

    print("Done.")


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as e:
        print(f"ERROR: command failed with exit code {e.returncode}", file=sys.stderr)
        sys.exit(e.returncode)

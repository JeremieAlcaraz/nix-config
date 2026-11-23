#!/usr/bin/env python3
import argparse
import json
import re
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Optional

ROOT = Path(__file__).resolve().parents[2]
SECRETS_FILE = ROOT / "secrets/common.yaml"
SERVICES_FILE = ROOT / "ops/tailscale/services.json"


def fail(msg: str, code: int = 1):
    print(f"ERROR: {msg}")
    sys.exit(code)


def decrypt_common_secrets() -> dict[str, str]:
    try:
        raw = subprocess.check_output(["sops", "-d", str(SECRETS_FILE)], text=True)
    except Exception as e:
        fail(f"cannot decrypt {SECRETS_FILE}: {e}")

    vals: dict[str, str] = {}
    for line in raw.splitlines():
        m = re.match(r'^([A-Za-z0-9_]+):\s*"?(.*?)"?\s*$', line)
        if m:
            vals[m.group(1)] = m.group(2)

    for key in ["tailscale_oauth_client_id", "tailscale_oauth_client_secret", "tailscale_tailnet"]:
        if not vals.get(key):
            fail(f"missing key in {SECRETS_FILE}: {key}")

    return vals


def get_oauth_token(client_id: str, client_secret: str) -> str:
    payload = urllib.parse.urlencode(
        {
            "client_id": client_id,
            "client_secret": client_secret,
            "grant_type": "client_credentials",
        }
    ).encode()
    req = urllib.request.Request(
        "https://api.tailscale.com/api/v2/oauth/token",
        data=payload,
        headers={"Content-Type": "application/x-www-form-urlencoded"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            resp = json.loads(r.read().decode())
    except Exception as e:
        fail(f"oauth token request failed: {e}")

    tok = resp.get("access_token", "")
    if not tok:
        fail("oauth response has no access_token")
    return tok


def strip_hujson(text: str) -> str:
    # Remove // comments while preserving strings.
    out = []
    i = 0
    in_str = False
    while i < len(text):
        ch = text[i]
        if ch == '"' and (i == 0 or text[i - 1] != "\\"):
            in_str = not in_str
            out.append(ch)
            i += 1
            continue
        if not in_str and ch == "/" and i + 1 < len(text) and text[i + 1] == "/":
            i += 2
            while i < len(text) and text[i] not in "\r\n":
                i += 1
            continue
        out.append(ch)
        i += 1

    cleaned = "".join(out)
    # Remove trailing commas before } or ]
    prev = None
    while prev != cleaned:
        prev = cleaned
        cleaned = re.sub(r",(\s*[}\]])", r"\1", cleaned)
    return cleaned


def get_acl(tailnet: str, token: str) -> tuple[str, dict]:
    url = f"https://api.tailscale.com/api/v2/tailnet/{urllib.parse.quote(tailnet, safe='')}/acl"
    req = urllib.request.Request(url, headers={"Authorization": f"Bearer {token}"}, method="GET")
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            raw = r.read().decode()
    except Exception as e:
        fail(f"failed to fetch ACL policy: {e}")

    try:
        parsed = json.loads(strip_hujson(raw))
    except Exception as e:
        fail(f"failed to parse ACL policy as HuJSON: {e}")

    return raw, parsed


def normalize_service_name(name: str) -> str:
    return name if name.startswith("svc:") else f"svc:{name}"


def _same_list_values(a: list[str], b: list[str]) -> bool:
    return sorted(a) == sorted(b)


def _grant_matches(grant: dict, src: list[str], dst: list[str], ip: list[str]) -> bool:
    return (
        isinstance(grant, dict)
        and _same_list_values(grant.get("src", []), src)
        and _same_list_values(grant.get("dst", []), dst)
        and _same_list_values(grant.get("ip", []), ip)
    )


def _ssh_rule_matches(rule: dict, src: list[str], dst: list[str], users: list[str], action: str = "accept") -> bool:
    return (
        isinstance(rule, dict)
        and rule.get("action", "accept") == action
        and _same_list_values(rule.get("src", []), src)
        and _same_list_values(rule.get("dst", []), dst)
        and _same_list_values(rule.get("users", []), users)
    )


def _service_access_sources(service: dict) -> Optional[list[str]]:
    if "accessSources" not in service:
        return None

    sources = service["accessSources"]
    if not isinstance(sources, list) or not sources or not all(isinstance(src, str) and src for src in sources):
        raise ValueError(f"service {service.get('name', '<unknown>')} accessSources must be a non-empty string list")
    if len(set(sources)) != len(sources):
        raise ValueError(f"service {service.get('name', '<unknown>')} accessSources contains duplicates")
    return sources


def _is_exact_service_port_grant(grant: dict, svc: str, serve_port: str) -> bool:
    return (
        isinstance(grant, dict)
        and grant.get("dst") == [svc]
        and grant.get("ip") == [serve_port]
    )


def _grant_overlaps_service_port(grant: dict, svc: str, serve_port: str) -> bool:
    if not isinstance(grant, dict):
        return False
    dst = grant.get("dst", [])
    ip = grant.get("ip", [])
    return (
        isinstance(dst, list)
        and svc in dst
        and isinstance(ip, list)
        and any(capability in ip for capability in (serve_port, f"tcp:{serve_port}", "*", "tcp:*"))
    )


def _legacy_acl_allows_all(acl: dict) -> bool:
    for rule in acl.get("acls", []):
        if not isinstance(rule, dict) or rule.get("action") != "accept":
            continue
        src = rule.get("src", [])
        dst = rule.get("dst", [])
        if (
            isinstance(src, list)
            and "*" in src
            and isinstance(dst, list)
            and ("*" in dst or "*:*" in dst)
        ):
            return True
    return False


def sync_policy(acl: dict, services: list[dict], direct_grants: list[dict], ssh_grants: Optional[list[dict]] = None, removed_services: Optional[list[str]] = None, removed_direct_grants: Optional[list[dict]] = None) -> tuple[dict, list[str]]:
    changes: list[str] = []

    auto = acl.setdefault("autoApprovers", {})
    auto_services = auto.setdefault("services", {})

    grants = acl.setdefault("grants", [])

    restricted_services = [service.get("name", "<unknown>") for service in services if "accessSources" in service]
    if restricted_services and _legacy_acl_allows_all(acl):
        names = ", ".join(str(name) for name in restricted_services)
        raise ValueError(
            f"accessSources for {names} cannot be enforced while a legacy ACL accepts * -> *:*; "
            "migrate that rule behind a separately reviewed tailnet-wide change"
        )

    removed = {normalize_service_name(s) for s in (removed_services or [])}
    for svc in sorted(removed):
        if svc in auto_services:
            del auto_services[svc]
            changes.append(f"autoApprovers.services remove {svc}")

    if removed:
        next_grants = []
        for grant in grants:
            if not isinstance(grant, dict):
                next_grants.append(grant)
                continue

            dst = grant.get("dst", [])
            if not isinstance(dst, list):
                next_grants.append(grant)
                continue

            stale_dst = [d for d in dst if d in removed]
            if not stale_dst:
                next_grants.append(grant)
                continue

            kept_dst = [d for d in dst if d not in removed]
            if kept_dst:
                grant = dict(grant)
                grant["dst"] = kept_dst
                next_grants.append(grant)
                changes.append(f"grants remove {stale_dst} from dst")
            else:
                changes.append(f"grants remove entry for {stale_dst}")

        acl["grants"] = grants = next_grants

    for service in services:
        svc = normalize_service_name(service["name"])
        tag = service.get("autoApproveTag", "tag:newmachine")

        current_tags = auto_services.get(svc)
        if not isinstance(current_tags, list):
            auto_services[svc] = [tag]
            changes.append(f"autoApprovers.services[{svc}] = [{tag}]")
        elif tag not in current_tags:
            current_tags.append(tag)
            changes.append(f"autoApprovers.services[{svc}] add {tag}")

        serve_port = str(service.get("servePort", 443))
        access_sources = _service_access_sources(service)

        if access_sources is None:
            # Preserve the historical behavior for existing service declarations.
            # Any grant that already covers the service and port remains authoritative.
            has_grant = False
            for grant in grants:
                if not isinstance(grant, dict):
                    continue
                dst = grant.get("dst", [])
                ip = grant.get("ip", [])
                if isinstance(dst, list) and svc in dst and isinstance(ip, list) and serve_port in ip:
                    has_grant = True
                    break

            if not has_grant:
                grants.append(
                    {
                        "src": ["autogroup:members"],
                        "dst": [svc],
                        "ip": [serve_port],
                    }
                )
                changes.append(f"grants add autogroup:members -> {svc}:{serve_port}")
            continue

        # accessSources makes this exact service/port grant inventory-owned and
        # convergent. It deliberately does not rewrite broader or combined grants.
        # Such grants remain visible in the dry-run and must be reviewed separately.
        next_grants = []
        has_desired_grant = False
        for grant in grants:
            if _grant_overlaps_service_port(grant, svc, serve_port) and not _is_exact_service_port_grant(grant, svc, serve_port):
                raise ValueError(f"service {svc} has an overlapping unmanaged grant on port {serve_port}")
            if not _is_exact_service_port_grant(grant, svc, serve_port):
                next_grants.append(grant)
                continue
            if _grant_matches(grant, access_sources, [svc], [serve_port]):
                has_desired_grant = True
                next_grants.append(grant)
            else:
                changes.append(f"grants remove stale exact entry for {svc}:{serve_port}")

        grants[:] = next_grants
        if not has_desired_grant:
            grants.append({"src": access_sources, "dst": [svc], "ip": [serve_port]})
            changes.append(f"grants add {access_sources} -> {svc}:{serve_port}")

    # Tombstones: drop only grants that exactly match a retired directGrants entry (src, dst, ip).
    for retired in removed_direct_grants or []:
        src, dst, ip = retired.get("src", []), retired.get("dst", []), retired.get("ip", [])
        if not (isinstance(src, list) and isinstance(dst, list) and isinstance(ip, list) and src and dst and ip):
            raise ValueError(f"removedDirectGrants entry {retired.get('name', '<unnamed>')} needs src, dst and ip")
        if any(_grant_matches(d, src, dst, ip) for d in direct_grants):
            raise ValueError(f"grant {retired.get('name', '<unnamed>')} is both declared and removed")
        kept = [g for g in grants if not _grant_matches(g, src, dst, ip)]
        if len(kept) != len(grants):
            acl["grants"] = grants = kept
            changes.append(f"grants remove {src} -> {dst}:{ip}")

    for direct in direct_grants:
        src = direct.get("src", [])
        dst = direct.get("dst", [])
        ip = direct.get("ip", [])
        if not (isinstance(src, list) and isinstance(dst, list) and isinstance(ip, list) and src and dst and ip):
            continue

        if not any(_grant_matches(g, src, dst, ip) for g in grants):
            grants.append({"src": src, "dst": dst, "ip": ip})
            changes.append(f"grants add {src} -> {dst}:{ip}")

    ssh_rules = acl.setdefault("ssh", [])
    for ssh_grant in ssh_grants or []:
        src = ssh_grant.get("src", [])
        dst = ssh_grant.get("dst", [])
        users = ssh_grant.get("users", [])
        action = ssh_grant.get("action", "accept")
        if not (isinstance(src, list) and isinstance(dst, list) and isinstance(users, list) and src and dst and users):
            continue

        if not any(_ssh_rule_matches(rule, src, dst, users, action) for rule in ssh_rules):
            ssh_rules.append({"action": action, "src": src, "dst": dst, "users": users})
            changes.append(f"ssh add {src} -> {dst} users={users}")

    return acl, changes


def put_acl(tailnet: str, token: str, acl: dict):
    url = f"https://api.tailscale.com/api/v2/tailnet/{urllib.parse.quote(tailnet, safe='')}/acl"
    body = json.dumps(acl, indent=2).encode()
    req = urllib.request.Request(
        url,
        data=body,
        headers={
            "Authorization": f"Bearer {token}",
            "Content-Type": "application/json",
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            _ = r.read().decode(errors="replace")
            print(f"Applied ACL policy (HTTP {r.status})")
    except urllib.error.HTTPError as e:
        msg = e.read().decode(errors="replace")
        fail(f"failed to apply ACL policy HTTP {e.code}: {msg[:300]}")
    except Exception as e:
        fail(f"failed to apply ACL policy: {e}")


def main():
    parser = argparse.ArgumentParser(description="Sync Tailscale autoApprovers/services policy from ops/tailscale/services.json")
    parser.add_argument("--apply", action="store_true", help="Apply changes to tailnet ACL policy")
    parser.add_argument("--service", help="Sync only one service name (without svc: prefix)")
    args = parser.parse_args()

    if not SERVICES_FILE.exists():
        fail(f"missing services file: {SERVICES_FILE}")

    cfg = json.loads(SERVICES_FILE.read_text())
    services = cfg.get("services", [])
    direct_grants = cfg.get("directGrants", [])
    ssh_grants = cfg.get("sshGrants", [])
    removed_services = cfg.get("removedServices", [])
    removed_direct_grants = cfg.get("removedDirectGrants", [])

    service_names = {normalize_service_name(s.get("name", "")) for s in services if isinstance(s, dict)}
    removed_names = {normalize_service_name(str(s)) for s in removed_services if s}
    conflicts = sorted(service_names & removed_names)
    if conflicts:
        fail(f"service(s) present in both services and removedServices: {', '.join(conflicts)}")

    if args.service:
        # Service-scoped runs should not alter direct grants, SSH grants, or removed service tombstones.
        direct_grants = []
        ssh_grants = []
        removed_services = []
        removed_direct_grants = []
        services = [s for s in services if s.get("name") == args.service]
        if not services:
            fail(f"service '{args.service}' not found in {SERVICES_FILE}")

    secrets = decrypt_common_secrets()
    token = get_oauth_token(secrets["tailscale_oauth_client_id"], secrets["tailscale_oauth_client_secret"])
    _, acl = get_acl(secrets["tailscale_tailnet"], token)

    try:
        next_acl, changes = sync_policy(acl, services, direct_grants, ssh_grants, removed_services, removed_direct_grants)
    except ValueError as e:
        fail(str(e))

    if not changes:
        print("No policy changes needed.")
        return

    print("Planned policy changes:")
    for c in changes:
        print(f"- {c}")

    if args.apply:
        put_acl(secrets["tailscale_tailnet"], token, next_acl)
    else:
        print("Dry-run only. Re-run with --apply to push ACL policy.")


if __name__ == "__main__":
    main()

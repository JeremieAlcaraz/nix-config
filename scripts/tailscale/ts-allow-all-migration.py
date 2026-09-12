#!/usr/bin/env python3
import argparse
import hashlib
import importlib.util
import json
import os
import subprocess
import sys
import urllib.parse
import urllib.request
from copy import deepcopy
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CONFIG_FILE = ROOT / "ops/tailscale/allow-all-migration.json"
POLICY_SCRIPT = ROOT / "scripts/tailscale/ts-policy-sync.py"
PLAN_VERSION = 1
APPLY_CONFIRMATION = "APPLY-TAILNET-ACL-MIGRATION"
ROLLBACK_CONFIRMATION = "ROLLBACK-TAILNET-ACL-MIGRATION"


def fail(message: str, code: int = 1):
    print(f"ERROR: {message}", file=sys.stderr)
    raise SystemExit(code)


def load_policy_api():
    spec = importlib.util.spec_from_file_location("ts_policy_sync", POLICY_SCRIPT)
    if spec is None or spec.loader is None:
        fail(f"cannot load {POLICY_SCRIPT}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def canonical_hash(value: object) -> str:
    payload = json.dumps(value, sort_keys=True, separators=(",", ":")).encode()
    return hashlib.sha256(payload).hexdigest()


def repository_head() -> str:
    return subprocess.check_output(["git", "-C", str(ROOT), "rev-parse", "HEAD"], text=True).strip()


def require_clean_repository(expected_head: str):
    current_head = repository_head()
    if current_head != expected_head:
        fail(f"repository HEAD drifted: plan={expected_head}, current={current_head}")
    status = subprocess.check_output(
        ["git", "-C", str(ROOT), "status", "--porcelain=v1", "--untracked-files=all"], text=True
    )
    if status:
        fail("repository is not clean; commit or discard changes before a live policy mutation")


def load_config() -> dict:
    config = json.loads(CONFIG_FILE.read_text())
    if config.get("version") != 1 or config.get("migration") != "replace-legacy-allow-all":
        fail(f"unsupported migration config in {CONFIG_FILE}")

    legacy = config.get("legacyAcl")
    if not isinstance(legacy, dict) or legacy.get("action") != "accept":
        fail("legacyAcl must identify one accept rule")
    for field in ("src", "dst"):
        values = legacy.get(field)
        if not isinstance(values, list) or not values or not all(isinstance(value, str) for value in values):
            fail(f"legacyAcl.{field} must be a non-empty string list")

    restricted = config.get("restrictedServices")
    if not isinstance(restricted, list) or not restricted or not all(
        isinstance(service, str) and service.startswith("svc:") for service in restricted
    ):
        fail("restrictedServices must be a non-empty svc:* list")

    preserved_service_ports = config.get("preserveServicePorts", {})
    if not isinstance(preserved_service_ports, dict):
        fail("preserveServicePorts must be an object")
    for service, ports in preserved_service_ports.items():
        if not isinstance(service, str) or not service.startswith("svc:"):
            fail("preserveServicePorts keys must use svc:* names")
        if not isinstance(ports, list) or not ports or not all(
            isinstance(port, str) and port.isdigit() for port in ports
        ):
            fail(f"preserveServicePorts[{service}] must be a non-empty string port list")
        if len(set(ports)) != len(ports):
            fail(f"preserveServicePorts[{service}] contains duplicates")

    for field in ("preserveDeviceDestinations", "preserveSubnetDestinations"):
        values = config.get(field)
        if not isinstance(values, list) or not all(isinstance(value, str) and value for value in values):
            fail(f"{field} must be a string list")
        if len(set(values)) != len(values):
            fail(f"{field} contains duplicates")

    access_tests = config.get("accessTests")
    if not isinstance(access_tests, list) or not access_tests:
        fail("accessTests must be a non-empty list")
    for test in access_tests:
        if not isinstance(test, dict):
            fail("each access test must be an object")
        outcomes = [field for field in ("accept", "deny") if field in test]
        if not isinstance(test.get("src"), str) or len(outcomes) != 1:
            fail("each access test needs one string src and exactly one accept or deny outcome")
        destinations = test[outcomes[0]]
        if not isinstance(destinations, list) or not destinations or not all(
            isinstance(destination, str) and destination for destination in destinations
        ):
            fail("each access test outcome must be a non-empty destination list")
    return config


def same_values(left: object, right: object) -> bool:
    return isinstance(left, list) and isinstance(right, list) and sorted(left) == sorted(right)


def matches_legacy_acl(rule: object, expected: dict) -> bool:
    return (
        isinstance(rule, dict)
        and set(rule) == set(expected)
        and rule.get("action") == expected["action"]
        and same_values(rule.get("src"), expected["src"])
        and same_values(rule.get("dst"), expected["dst"])
    )


def grant_matches(left: object, right: dict) -> bool:
    return (
        isinstance(left, dict)
        and same_values(left.get("src"), right["src"])
        and same_values(left.get("dst"), right["dst"])
        and same_values(left.get("ip"), right["ip"])
    )


def append_grant_once(grants: list, grant: dict):
    if not any(grant_matches(existing, grant) for existing in grants):
        grants.append(grant)


def normalize_service_ports(service: dict) -> list[str]:
    ports = service.get("ports", [])
    if not isinstance(ports, list) or not ports:
        raise ValueError(f"live service {service.get('name', '<unknown>')} has no declared ports")

    result = []
    for port in ports:
        if not isinstance(port, str) or not port.startswith("tcp:") or not port.removeprefix("tcp:").isdigit():
            raise ValueError(f"live service {service.get('name', '<unknown>')} has unsupported port {port!r}")
        result.append(port.removeprefix("tcp:"))
    return result


def snapshot_live_services(live_services: list[dict]) -> list[dict]:
    snapshot = []
    seen = set()
    for service in sorted(live_services, key=lambda item: item.get("name", "")):
        name = service.get("name")
        if not isinstance(name, str) or not name.startswith("svc:"):
            raise ValueError(f"invalid live service name {name!r}")
        if name in seen:
            raise ValueError(f"duplicate live service {name}")
        seen.add(name)
        ports = normalize_service_ports(service)
        snapshot.append({"name": name, "ports": [f"tcp:{port}" for port in ports]})
    return snapshot


def build_migrated_policy(current: dict, live_services: list[dict], config: dict) -> tuple[dict, dict]:
    current_selectors = json.dumps(current, sort_keys=True)
    replacement_selectors = config["preserveDeviceDestinations"]
    if '"autogroup:members"' in current_selectors and "autogroup:member" in replacement_selectors:
        raise ValueError("replacement must use legacy autogroup:members while the current policy still uses it")
    if '"autogroup:member"' in current_selectors and "autogroup:members" in replacement_selectors:
        raise ValueError("replacement must use autogroup:member after the current policy has migrated to it")

    policy = deepcopy(current)
    acls = policy.get("acls", [])
    if not isinstance(acls, list):
        raise ValueError("policy acls must be a list")

    matching = [rule for rule in acls if matches_legacy_acl(rule, config["legacyAcl"])]
    if len(matching) != 1:
        raise ValueError(f"expected exactly one legacy allow-all ACL, found {len(matching)}")
    policy["acls"] = [rule for rule in acls if not matches_legacy_acl(rule, config["legacyAcl"])]

    grants = policy.setdefault("grants", [])
    if not isinstance(grants, list):
        raise ValueError("policy grants must be a list")

    preserved_destinations = config["preserveDeviceDestinations"] + config["preserveSubnetDestinations"]
    if not preserved_destinations:
        raise ValueError("at least one direct destination must be preserved")
    append_grant_once(grants, {"src": ["*"], "dst": preserved_destinations, "ip": ["*"]})

    restricted = set(config["restrictedServices"])
    service_snapshot = snapshot_live_services(live_services)
    live_names = {service["name"] for service in service_snapshot}
    for service in service_snapshot:
        name = service["name"]
        ports = [port.removeprefix("tcp:") for port in service["ports"]]
        if name not in restricted:
            append_grant_once(grants, {"src": ["*"], "dst": [name], "ip": ports})

    missing_restricted = sorted(restricted - live_names)
    if missing_restricted:
        raise ValueError(f"restricted service(s) not live: {', '.join(missing_restricted)}")

    preserved_service_ports = config.get("preserveServicePorts", {})
    missing_preserved_services = sorted(set(preserved_service_ports) - live_names)
    if missing_preserved_services:
        raise ValueError(f"preserved service(s) not live: {', '.join(missing_preserved_services)}")
    for service, ports in sorted(preserved_service_ports.items()):
        append_grant_once(grants, {"src": ["*"], "dst": [service], "ip": ports})

    for restricted_service in sorted(restricted):
        matching_grants = [
            grant
            for grant in grants
            if isinstance(grant, dict)
            and isinstance(grant.get("dst"), list)
            and restricted_service in grant["dst"]
        ]
        if not matching_grants:
            raise ValueError(f"restricted service {restricted_service} has no explicit grant")
        if any(isinstance(grant.get("src"), list) and "*" in grant["src"] for grant in matching_grants):
            raise ValueError(f"restricted service {restricted_service} still has a wildcard source grant")

    tests = policy.setdefault("tests", [])
    if not isinstance(tests, list):
        raise ValueError("policy tests must be a list")
    for test in config["accessTests"]:
        if not isinstance(test, dict) or not isinstance(test.get("src"), str):
            raise ValueError("each access test must contain one string src")
        if test not in tests:
            tests.append(deepcopy(test))

    metadata = {
        "removedLegacyAcl": config["legacyAcl"],
        "preservedDirectDestinations": preserved_destinations,
        "liveServices": service_snapshot,
        "restrictedServices": sorted(restricted),
        "preservedServicePorts": deepcopy(preserved_service_ports),
        "accessTests": deepcopy(config["accessTests"]),
    }
    return policy, metadata


def get_live_services(tailnet: str, token: str) -> list[dict]:
    url = f"https://api.tailscale.com/api/v2/tailnet/{urllib.parse.quote(tailnet, safe='')}/services"
    request = urllib.request.Request(url, headers={"Authorization": f"Bearer {token}"}, method="GET")
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            payload = json.loads(response.read().decode())
    except Exception as error:
        fail(f"failed to list live Tailscale services: {error}")
    services = payload.get("vipServices")
    if not isinstance(services, list):
        fail("Tailscale services response has no vipServices list")
    return services


def private_output_path(raw_path: str) -> Path:
    path = Path(raw_path).expanduser().resolve()
    try:
        path.relative_to(ROOT)
    except ValueError:
        pass
    else:
        fail("plan artifacts contain a full policy snapshot and must be written outside the Git repository")
    path.parent.mkdir(parents=True, exist_ok=True)
    return path


def write_private_json(path: Path, payload: dict):
    flags = os.O_WRONLY | os.O_CREAT | os.O_TRUNC
    descriptor = os.open(path, flags, 0o600)
    with os.fdopen(descriptor, "w") as handle:
        json.dump(payload, handle, indent=2)
        handle.write("\n")
    os.chmod(path, 0o600)


def load_plan(path: str) -> dict:
    plan_path = Path(path).expanduser().resolve()
    plan = json.loads(plan_path.read_text())
    if plan.get("planVersion") != PLAN_VERSION or plan.get("migration") != "replace-legacy-allow-all":
        fail(f"unsupported plan artifact: {plan_path}")
    for field in ("repositoryHead", "beforePolicy", "afterPolicy", "beforeSha256", "afterSha256"):
        if field not in plan:
            fail(f"plan artifact missing {field}")
    if canonical_hash(plan["beforePolicy"]) != plan["beforeSha256"]:
        fail("plan beforePolicy checksum mismatch")
    if canonical_hash(plan["afterPolicy"]) != plan["afterSha256"]:
        fail("plan afterPolicy checksum mismatch")
    return plan


def command_plan(output: str):
    api = load_policy_api()
    secrets = api.decrypt_common_secrets()
    token = api.get_oauth_token(secrets["tailscale_oauth_client_id"], secrets["tailscale_oauth_client_secret"])
    _, current = api.get_acl(secrets["tailscale_tailnet"], token)
    live_services = get_live_services(secrets["tailscale_tailnet"], token)
    config = load_config()
    try:
        desired, metadata = build_migrated_policy(current, live_services, config)
    except ValueError as error:
        fail(str(error))

    plan = {
        "planVersion": PLAN_VERSION,
        "migration": config["migration"],
        "generatedAt": datetime.now(timezone.utc).isoformat(),
        "repositoryHead": repository_head(),
        "configSha256": canonical_hash(config),
        "beforeSha256": canonical_hash(current),
        "afterSha256": canonical_hash(desired),
        "beforePolicy": current,
        "afterPolicy": desired,
        "summary": metadata,
    }
    path = private_output_path(output)
    write_private_json(path, plan)
    print(f"Plan written with mode 0600: {path}")
    print(f"- before: {plan['beforeSha256']}")
    print(f"- after:  {plan['afterSha256']}")
    print(f"- live services preserved: {len(metadata['liveServices']) - len(metadata['restrictedServices'])}")
    print(f"- restricted services: {', '.join(metadata['restrictedServices'])}")
    print("No live policy mutation was performed.")


def command_apply(plan_path: str, confirmation: str):
    if confirmation != APPLY_CONFIRMATION:
        fail(f"apply requires --confirm {APPLY_CONFIRMATION}")
    plan = load_plan(plan_path)
    require_clean_repository(plan["repositoryHead"])
    if canonical_hash(load_config()) != plan["configSha256"]:
        fail("migration config drifted after the plan was generated")

    api = load_policy_api()
    secrets = api.decrypt_common_secrets()
    token = api.get_oauth_token(secrets["tailscale_oauth_client_id"], secrets["tailscale_oauth_client_secret"])
    _, current = api.get_acl(secrets["tailscale_tailnet"], token)
    if canonical_hash(current) != plan["beforeSha256"]:
        fail("live policy drifted after planning; generate and review a new plan")
    try:
        live_services = snapshot_live_services(get_live_services(secrets["tailscale_tailnet"], token))
    except ValueError as error:
        fail(str(error))
    if live_services != plan.get("summary", {}).get("liveServices"):
        fail("live Tailscale services drifted after planning; generate and review a new plan")

    api.put_acl(secrets["tailscale_tailnet"], token, plan["afterPolicy"])
    _, observed = api.get_acl(secrets["tailscale_tailnet"], token)
    if canonical_hash(observed) != plan["afterSha256"]:
        fail(f"post-apply verification failed; use the reviewed plan to rollback with {ROLLBACK_CONFIRMATION}")
    print("Migration applied and checksum verified.")
    print(f"Rollback artifact: {Path(plan_path).expanduser().resolve()}")


def command_rollback(plan_path: str, confirmation: str):
    if confirmation != ROLLBACK_CONFIRMATION:
        fail(f"rollback requires --confirm {ROLLBACK_CONFIRMATION}")
    plan = load_plan(plan_path)
    api = load_policy_api()
    secrets = api.decrypt_common_secrets()
    token = api.get_oauth_token(secrets["tailscale_oauth_client_id"], secrets["tailscale_oauth_client_secret"])
    _, current = api.get_acl(secrets["tailscale_tailnet"], token)
    if canonical_hash(current) != plan["afterSha256"]:
        fail("live policy no longer matches the reviewed post-migration state; refusing to overwrite drift")

    api.put_acl(secrets["tailscale_tailnet"], token, plan["beforePolicy"])
    _, observed = api.get_acl(secrets["tailscale_tailnet"], token)
    if canonical_hash(observed) != plan["beforeSha256"]:
        fail("rollback verification failed")
    print("Rollback applied and original policy checksum verified.")


def main():
    parser = argparse.ArgumentParser(description="Plan, apply or rollback the legacy Tailscale allow-all migration")
    subparsers = parser.add_subparsers(dest="command", required=True)

    plan_parser = subparsers.add_parser("plan", help="create a private review and rollback artifact")
    plan_parser.add_argument("--output", required=True)

    apply_parser = subparsers.add_parser("apply", help="apply one exact reviewed plan")
    apply_parser.add_argument("--plan", required=True)
    apply_parser.add_argument("--confirm", required=True)

    rollback_parser = subparsers.add_parser("rollback", help="restore the exact pre-migration policy")
    rollback_parser.add_argument("--plan", required=True)
    rollback_parser.add_argument("--confirm", required=True)

    args = parser.parse_args()
    if args.command == "plan":
        command_plan(args.output)
    elif args.command == "apply":
        command_apply(args.plan, args.confirm)
    else:
        command_rollback(args.plan, args.confirm)


if __name__ == "__main__":
    main()

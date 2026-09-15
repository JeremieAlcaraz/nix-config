#!/usr/bin/env python3
"""Guarded MimiRemind consumer onboarding and revocation workflow."""

from __future__ import annotations

import argparse
import contextlib
import fcntl
import hashlib
import ipaddress
import json
import os
import shlex
import stat
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[2]
SERVICE_URL = "https://host.tailnet.example"
STATE_ROOT = Path(os.environ.get("MIMIREMIND_CONSUMER_STATE_DIR", Path.home() / ".local/state/mimiremind-consumers"))
PHASES = ("tailscale", "credential-issue", "credential-deliver", "registry")


class WorkflowError(RuntimeError):
    pass


def canonical(value: Any) -> bytes:
    return (json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False) + "\n").encode()


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def run(command: list[str], *, input_data: bytes | None = None, capture: bool = True) -> subprocess.CompletedProcess[bytes]:
    try:
        return subprocess.run(command, input=input_data, capture_output=capture, check=True)
    except FileNotFoundError as exc:
        raise WorkflowError(f"required command is unavailable: {command[0]}") from exc
    except subprocess.CalledProcessError as exc:
        detail = (exc.stderr or b"").decode(errors="replace").strip()
        raise WorkflowError(f"command failed ({command[0]}): {detail or 'no diagnostic'}") from exc


def git(root: Path, *args: str) -> str:
    return run(["git", "-C", str(root), *args]).stdout.decode().strip()


def ensure_identifier(value: str, field: str) -> str:
    import re
    if not re.fullmatch(r"[a-z][a-z0-9]*(?:-[a-z0-9]+)*", value):
        raise WorkflowError(f"invalid {field}: {value!r}")
    return value


def parse_manifest(root: Path, consumer_id: str) -> dict[str, Any]:
    result = run([
        str(root / "scripts/mimiremind/consumer-registry.py"), "validate", "--root", str(root)
    ])
    del result
    path = root / "ops/mimiremind/consumers/manifests" / f"{consumer_id}.yaml"
    if not path.is_file():
        raise WorkflowError(f"consumer manifest not found: {path}")
    value = json.loads(run(["yq", "-o=json", str(path)]).stdout)
    if value.get("id") != consumer_id:
        raise WorkflowError(f"manifest filename and consumer id differ: {path}")
    return value


def service_config(root: Path) -> tuple[Path, dict[str, Any]]:
    path = root / "ops/tailscale/services.json"
    return path, json.loads(path.read_text())


def mimiremind_service(config: dict[str, Any]) -> dict[str, Any]:
    matches = [item for item in config.get("services", []) if item.get("name") == "mimiremind"]
    if len(matches) != 1:
        raise WorkflowError("ops/tailscale/services.json must declare exactly one mimiremind service")
    return matches[0]


def relevant_paths(root: Path, consumer_id: str) -> list[Path]:
    return [
        root / "ops/mimiremind/consumers/v1.schema.json",
        root / "ops/mimiremind/consumers/manifests" / f"{consumer_id}.yaml",
        root / "ops/mimiremind/generated/consumers.json",
        root / "ops/tailscale/services.json",
    ]


def require_committed(root: Path, paths: list[Path]) -> None:
    for path in paths:
        relative = str(path.relative_to(root))
        if not path.is_file():
            raise WorkflowError(f"required declaration is missing: {relative}")
        try:
            git(root, "ls-files", "--error-unmatch", relative)
        except WorkflowError as exc:
            raise WorkflowError(f"declaration must be committed before planning: {relative}") from exc
    relative_paths = [str(path.relative_to(root)) for path in paths]
    if subprocess.run(["git", "-C", str(root), "diff", "--quiet", "HEAD", "--", *relative_paths]).returncode != 0:
        raise WorkflowError("consumer declarations differ from committed HEAD")


def plan_payload(root: Path, args: argparse.Namespace) -> dict[str, Any]:
    consumer_id = ensure_identifier(args.consumer, "consumer id")
    manifest = parse_manifest(root, consumer_id)
    paths = relevant_paths(root, consumer_id)
    require_committed(root, paths)
    registry_path = root / "ops/mimiremind/generated/consumers.json"
    run([str(root / "scripts/mimiremind/consumer-registry.py"), "check", "--root", str(root)])

    try:
        source = str(ipaddress.ip_address(args.tailscale_source))
    except ValueError as exc:
        raise WorkflowError("--tailscale-source must be one IPv4 or IPv6 address") from exc
    services_path, services = service_config(root)
    service = mimiremind_service(services)
    if source not in service.get("accessSources", []):
        raise WorkflowError(
            f"Tailscale source {source} is not committed in mimiremind accessSources; update and review the declarative policy first"
        )
    credential_path = Path(args.credential_path)
    if not credential_path.is_absolute() or not str(credential_path).startswith("/etc/"):
        raise WorkflowError("automated credential destination must be an absolute path below /etc")
    if manifest["host"] == "marigold":
        raise WorkflowError("local workstation credentials require a separate operator workflow")

    return {
        "version": 1,
        "consumer": {
            "id": consumer_id,
            "display_name": manifest["display_name"],
            "host": manifest["host"],
            "environment": manifest["environment"],
            "sdk": manifest["sdk"],
            "scopes": sorted(manifest["scopes"]),
        },
        "service_url": SERVICE_URL,
        "tailscale": {"source": source, "service": "svc:mimiremind", "port": 443},
        "credential": {"delivery": "tailscale-ssh", "path": str(credential_path), "owner": "root", "group": "root", "mode": "0600"},
        "repository": {
            "commit": git(root, "rev-parse", "HEAD"),
            "manifest_sha256": sha256(paths[1]),
            "registry_sha256": sha256(registry_path),
            "tailscale_services_sha256": sha256(services_path),
        },
        "actions": ["credential-issue", "credential-deliver", "registry", "tailscale", "check"],
    }


def with_plan_hash(payload: dict[str, Any]) -> dict[str, Any]:
    result = dict(payload)
    result["plan_hash"] = hashlib.sha256(canonical(payload)).hexdigest()
    return result


def atomic_write(path: Path, payload: bytes, mode: int = 0o600) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(payload)
            handle.flush()
            os.fsync(handle.fileno())
        os.chmod(temporary, mode)
        os.replace(temporary, path)
    finally:
        try:
            os.unlink(temporary)
        except FileNotFoundError:
            pass


def load_plan(path: Path, root: Path, *, require_current: bool = True) -> dict[str, Any]:
    try:
        plan = json.loads(path.read_text())
    except (OSError, json.JSONDecodeError) as exc:
        raise WorkflowError(f"cannot load plan {path}: {exc}") from exc
    plan_hash = plan.pop("plan_hash", None)
    actual = hashlib.sha256(canonical(plan)).hexdigest()
    plan["plan_hash"] = plan_hash
    if not isinstance(plan_hash, str) or plan_hash != actual:
        raise WorkflowError("plan hash is invalid or plan content was altered")
    if require_current:
        consumer_id = plan["consumer"]["id"]
        paths = relevant_paths(root, consumer_id)
        require_committed(root, paths)
        expected = plan["repository"]
        observed = {
            "commit": git(root, "rev-parse", "HEAD"),
            "manifest_sha256": sha256(paths[1]),
            "registry_sha256": sha256(paths[2]),
            "tailscale_services_sha256": sha256(paths[3]),
        }
        if observed != expected:
            raise WorkflowError("plan is stale: repository commit or declarations changed")
    return plan


def state_path(consumer_id: str) -> Path:
    return STATE_ROOT / f"{consumer_id}.json"


@contextlib.contextmanager
def consumer_lock(consumer_id: str):
    STATE_ROOT.mkdir(parents=True, exist_ok=True, mode=0o700)
    os.chmod(STATE_ROOT, 0o700)
    lock_path = STATE_ROOT / f"{consumer_id}.lock"
    with lock_path.open("a+b") as handle:
        os.chmod(lock_path, 0o600)
        try:
            fcntl.flock(handle.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as exc:
            raise WorkflowError(f"another workflow operation is active for {consumer_id}") from exc
        try:
            yield
        finally:
            fcntl.flock(handle.fileno(), fcntl.LOCK_UN)


def load_state(consumer_id: str) -> dict[str, Any]:
    path = state_path(consumer_id)
    try:
        mode = stat.S_IMODE(path.stat().st_mode)
        if mode != 0o600:
            raise WorkflowError(f"unsafe workflow state permissions on {path}: expected 0600")
        return json.loads(path.read_text())
    except FileNotFoundError as exc:
        raise WorkflowError(f"workflow state not found for {consumer_id}") from exc


def save_state(consumer_id: str, value: dict[str, Any]) -> None:
    atomic_write(state_path(consumer_id), canonical(value), 0o600)


def workflow_state(plan: dict[str, Any], *, create: bool = False) -> dict[str, Any]:
    consumer_id = plan["consumer"]["id"]
    try:
        state = load_state(consumer_id)
    except WorkflowError:
        if not create:
            raise
        state = {
            "version": 1,
            "plan_hash": plan["plan_hash"],
            "phases": {},
            "delivered": False,
            "revoked": False,
        }
    if state.get("plan_hash") != plan["plan_hash"]:
        raise WorkflowError("workflow state belongs to a different plan")
    state.setdefault("phases", {})
    return state


def require_phase(plan: dict[str, Any], phase: str) -> dict[str, Any]:
    try:
        state = workflow_state(plan)
    except WorkflowError as exc:
        if "workflow state not found" not in str(exc):
            raise
        raise WorkflowError(f"phase {phase!r} must complete first") from exc
    if not state["phases"].get(phase):
        raise WorkflowError(f"phase {phase!r} must complete first")
    return state


def mark_phase(plan: dict[str, Any], phase: str, *, create: bool = False) -> dict[str, Any]:
    state = workflow_state(plan, create=create)
    state["phases"][phase] = True
    save_state(plan["consumer"]["id"], state)
    return state


def crocus_command(*parts: str) -> list[str]:
    prefix = shlex.split(os.environ.get("MIMIREMIND_CROCUS_SSH", "ssh crocus"))
    return [*prefix, *parts]


def tailscale_command(*parts: str) -> list[str]:
    prefix = shlex.split(os.environ.get("MIMIREMIND_TAILSCALE", "tailscale"))
    return [*prefix, *parts]


def daemon_credential_command(plan: dict[str, Any], action: str, *arguments: str) -> list[str]:
    command = (
        "pct exec 110 -- env MIMIREMIND_DB=/opt/reminderd/reminders.sqlite "
        "/opt/reminderd/reminderd credentials " + action + " " + " ".join(shlex.quote(item) for item in arguments)
    )
    return crocus_command(command)


def apply_tailscale(root: Path, plan: dict[str, Any]) -> None:
    run([str(root / "scripts/tailscale/ts-policy-sync.py"), "--apply", "--service", "mimiremind"], capture=False)


def rollback_failed_tailscale_activation(root: Path, plan: dict[str, Any]) -> None:
    consumer = plan["consumer"]
    state = workflow_state(plan)
    registry_hash = plan["repository"]["registry_sha256"]
    failures: list[str] = []
    try:
        run([
            str(root / "hosts/calendula/scripts/configure-mimiremind-consumers.sh"),
            "rollback", f"rollback:{registry_hash}",
        ], capture=False)
    except WorkflowError as exc:
        failures.append(f"registry rollback: {exc}")
    key_id = state.get("key_id")
    if key_id and not state.get("revoked"):
        try:
            revoke_key(key_id)
            state["revoked"] = True
        except WorkflowError as exc:
            failures.append(f"credential revoke: {exc}")
    if state.get("delivered"):
        try:
            run(tailscale_command(
                "ssh", f"root@{consumer['host']}",
                f"rm -f -- {shlex.quote(plan['credential']['path'])}",
            ))
            state["delivered"] = False
        except WorkflowError as exc:
            failures.append(f"credential removal: {exc}")
    state["phases"]["registry"] = False
    state["phases"]["tailscale"] = False
    save_state(consumer["id"], state)
    if failures:
        raise WorkflowError("Tailscale activation failed and rollback is incomplete: " + "; ".join(failures))


def issue_credential(plan: dict[str, Any]) -> None:
    consumer = plan["consumer"]
    consumer_id = consumer["id"]
    state = workflow_state(plan, create=True)
    if state.get("key_id") and not state.get("revoked"):
        raise WorkflowError("an issued credential already exists for this plan; deliver or revoke it before retrying")
    output = f"/run/mimiremind-credentials/{consumer_id}-{plan['plan_hash']}.env"
    prepare = crocus_command(
        "pct exec 110 -- sh -lc 'install -d -o root -g root -m 0700 /run/mimiremind-credentials'"
    )
    run(prepare)
    arguments = ["--consumer", consumer_id]
    for scope in consumer["scopes"]:
        arguments += ["--scope", scope]
    arguments += [
        "--environment", consumer["environment"],
        "--description", f"Infra consumer workflow for {consumer_id}",
        "--output", output,
        "--confirm", f"issue:{consumer_id}",
    ]
    result = run(daemon_credential_command(plan, "issue", *arguments))
    try:
        metadata = json.loads(result.stdout)
        key_id = metadata["key_id"]
    except (json.JSONDecodeError, KeyError) as exc:
        cleanup_ephemeral(output)
        raise WorkflowError("credential issue returned invalid redacted metadata; ephemeral output was removed") from exc
    state.update({
        "key_id": key_id,
        "ephemeral_output": output,
        "delivered": False,
        "revoked": False,
    })
    state["phases"]["credential-issue"] = True
    try:
        save_state(consumer_id, state)
    except Exception as exc:
        try:
            revoke_key(key_id)
        finally:
            cleanup_ephemeral(output)
        raise WorkflowError("cannot persist credential state; issued key was revoked and output removed") from exc
    print(json.dumps({"consumer_id": consumer_id, "key_id": key_id, "status": "issued", "secret": "redacted"}))


def cleanup_ephemeral(path: str) -> None:
    run(crocus_command(f"pct exec 110 -- rm -f -- {shlex.quote(path)}"))


def revoke_key(key_id: str) -> None:
    run(daemon_credential_command({}, "revoke", "--key-id", key_id, "--confirm", f"revoke:{key_id}"))


def deliver_credential(plan: dict[str, Any]) -> None:
    consumer_id = plan["consumer"]["id"]
    host = plan["consumer"]["host"]
    destination = plan["credential"]["path"]
    state = require_phase(plan, "credential-issue")
    if state.get("revoked"):
        raise WorkflowError("credential state does not match the active plan")
    if state.get("delivered"):
        print(json.dumps({"consumer_id": consumer_id, "key_id": state["key_id"], "status": "already-delivered"}))
        return
    source_path = state["ephemeral_output"]
    source = subprocess.Popen(
        crocus_command(
            "pct exec 110 -- sh -lc "
            + shlex.quote(f"printf 'MIMIREMIND_URL={SERVICE_URL}\\n'; cat -- {source_path}")
        ),
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    quoted_destination = shlex.quote(destination)
    remote_script = (
        "set -euo pipefail; "
        f"install -d -o root -g root -m 0755 {shlex.quote(str(Path(destination).parent))}; "
        f"tmp=$(mktemp {quoted_destination}.XXXXXX); trap 'rm -f \"$tmp\"' EXIT; "
        "cat >\"$tmp\"; chown root:root \"$tmp\"; chmod 0600 \"$tmp\"; "
        f"mv -f \"$tmp\" {quoted_destination}"
    )
    destination_process = subprocess.run(
        tailscale_command("ssh", f"root@{host}", remote_script),
        stdin=source.stdout,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    assert source.stdout is not None
    source.stdout.close()
    source_stderr = source.stderr.read() if source.stderr else b""
    source_code = source.wait()
    if source_code != 0 or destination_process.returncode != 0:
        try:
            revoke_key(state["key_id"])
            subprocess.run(
                tailscale_command("ssh", f"root@{host}", f"rm -f -- {quoted_destination}"),
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
        finally:
            cleanup_ephemeral(source_path)
        state["revoked"] = True
        save_state(consumer_id, state)
        detail = (source_stderr + destination_process.stderr).decode(errors="replace").strip()
        raise WorkflowError(f"credential delivery failed; issued key was revoked and source removed: {detail}")
    cleanup_ephemeral(source_path)
    verification = (
        f"test \"$(stat -c '%U:%G:%a' {quoted_destination})\" = root:root:600; "
        f"grep -Fqx 'MIMIREMIND_URL={SERVICE_URL}' {quoted_destination}; "
        f"grep -Eq '^MIMIREMIND_API_TOKEN=mmr_[A-Za-z0-9_-]+$' {quoted_destination}"
    )
    try:
        run(tailscale_command("ssh", f"root@{host}", verification))
    except WorkflowError:
        revoke_key(state["key_id"])
        run(tailscale_command("ssh", f"root@{host}", f"rm -f -- {quoted_destination}"))
        state["revoked"] = True
        save_state(consumer_id, state)
        raise WorkflowError("credential verification failed; destination removed and issued key revoked")
    state["delivered"] = True
    state["ephemeral_output"] = None
    state["phases"]["credential-deliver"] = True
    save_state(consumer_id, state)
    print(json.dumps({"consumer_id": consumer_id, "key_id": state["key_id"], "status": "delivered", "secret": "redacted"}))


def apply_registry(root: Path, plan: dict[str, Any]) -> None:
    registry_hash = plan["repository"]["registry_sha256"]
    script = str(root / "hosts/calendula/scripts/configure-mimiremind-consumers.sh")
    try:
        run([script, "apply", f"registry:{registry_hash}"], capture=False)
    except WorkflowError as apply_error:
        try:
            run([script, "rollback", f"rollback:{registry_hash}"], capture=False)
        except WorkflowError as rollback_error:
            raise WorkflowError(
                f"registry apply failed and automatic rollback also failed: {rollback_error}"
            ) from apply_error
        raise WorkflowError("registry apply failed; previous runtime registry was restored") from apply_error


def check_consumer(plan: dict[str, Any]) -> None:
    consumer = plan["consumer"]
    state = require_phase(plan, "tailscale")
    if not state.get("delivered") or state.get("revoked"):
        raise WorkflowError("consumer credential is not delivered and active")
    command = [
        "ssh", f"root@{consumer['host']}",
        "mimiremindctl", "--url", SERVICE_URL,
        "--token-file", plan["credential"]["path"],
        "--source", consumer["id"], "--json", "consumer", "check",
        "--lead-time", "24h", "--confirm", f"check:{consumer['id']}",
    ]
    run(tailscale_command(*command), capture=False)
    mark_phase(plan, "check")


def revoke_consumer(plan: dict[str, Any]) -> None:
    consumer = plan["consumer"]
    state = workflow_state(plan)
    key_id = state.get("key_id")
    if not key_id:
        raise WorkflowError("no issued credential exists for this plan")
    revoke_key(key_id)
    destination = shlex.quote(plan["credential"]["path"])
    if state.get("delivered"):
        run(tailscale_command("ssh", f"root@{consumer['host']}", f"rm -f -- {destination}"))
    if state.get("ephemeral_output"):
        cleanup_ephemeral(state["ephemeral_output"])
    state["revoked"] = True
    state["delivered"] = False
    state["ephemeral_output"] = None
    save_state(consumer["id"], state)
    print(json.dumps({"consumer_id": consumer["id"], "key_id": key_id, "status": "revoked", "history": "preserved"}))


def command_new(args: argparse.Namespace) -> None:
    consumer_id = ensure_identifier(args.consumer, "consumer id")
    host = ensure_identifier(args.host, "host")
    scopes = list(args.scope or [])
    if args.scopes and args.scopes != "all":
        scopes.extend(scope.strip() for scope in args.scopes.split(",") if scope.strip())
    if not scopes:
        scopes = ["reminders:create", "reminders:list-own", "reminders:cancel-own"]
    allowed_scopes = {"reminders:create", "reminders:list-own", "reminders:cancel-own"}
    if len(scopes) != len(set(scopes)) or set(scopes) - allowed_scopes:
        raise WorkflowError("scopes must be unique values from the MimiRemind consumer scope contract")
    print(f"api_version: infra.jeremiealcaraz.com/mimiremind-consumer/v1")
    print(f"id: {consumer_id}")
    print(f"display_name: {json.dumps(args.display_name, ensure_ascii=False)}")
    print(f"host: {host}")
    print(f"kind: {args.kind}")
    print(f"environment: {args.environment}")
    print(f"sdk: {args.sdk}")
    print("scopes:")
    for scope in scopes:
        print(f"  - {scope}")


def command_list(root: Path, args: argparse.Namespace) -> None:
    registry = json.loads((root / "ops/mimiremind/generated/consumers.json").read_text())
    if args.json:
        print(json.dumps(registry, indent=2, ensure_ascii=False))
        return
    for item in registry["consumers"]:
        print(f"{item['id']:<24} {item['host']:<16} {item['kind']}")


def parser() -> argparse.ArgumentParser:
    result = argparse.ArgumentParser(description=__doc__)
    result.add_argument("--root", type=Path, default=ROOT)
    commands = result.add_subparsers(dest="command", required=True)
    new = commands.add_parser("new", help="print a manifest template without mutation")
    new.add_argument("--consumer", required=True)
    new.add_argument("--display-name", required=True)
    new.add_argument("--host", required=True)
    new.add_argument("--kind", choices=("application relay", "Pi extension", "remote Pi runtime"), required=True)
    new.add_argument("--environment", choices=("personal", "production", "sandbox"), required=True)
    new.add_argument("--sdk", choices=("go", "typescript", "pi-extension", "http"), required=True)
    new.add_argument("--scope", action="append")
    new.add_argument("--scopes", help="comma-separated scopes, or all for the standard three", default="all")
    plan = commands.add_parser("plan", help="write a deterministic non-secret plan")
    plan.add_argument("--consumer", required=True)
    plan.add_argument("--tailscale-source", required=True)
    plan.add_argument("--credential-path", required=True)
    plan.add_argument("--output", type=Path, required=True)
    apply = commands.add_parser("apply", help="apply one separately approved phase")
    apply.add_argument("--plan", type=Path, required=True)
    apply.add_argument("--phase", choices=PHASES, required=True)
    apply.add_argument("--confirm", required=True)
    check = commands.add_parser("check", help="run controlled create/list/cancel certification")
    check.add_argument("--plan", type=Path, required=True)
    check.add_argument("--confirm", required=True)
    revoke = commands.add_parser("revoke", help="revoke authority and remove delivered credential")
    revoke.add_argument("--plan", type=Path, required=True)
    revoke.add_argument("--confirm", required=True)
    listing = commands.add_parser("list", help="list declared consumers without live access")
    listing.add_argument("--json", action="store_true")
    return result


def main() -> int:
    args = parser().parse_args()
    root = args.root.resolve()
    try:
        if args.command == "new":
            command_new(args)
        elif args.command == "list":
            command_list(root, args)
        elif args.command == "plan":
            output = args.output.resolve()
            try:
                output.relative_to(root)
            except ValueError:
                pass
            else:
                raise WorkflowError("plan output must be outside the Git repository")
            plan = with_plan_hash(plan_payload(root, args))
            atomic_write(output, json.dumps(plan, indent=2, ensure_ascii=False).encode() + b"\n")
            print(json.dumps({
                "consumer_id": plan["consumer"]["id"],
                "plan": str(output),
                "plan_hash": plan["plan_hash"],
                "approvals": {phase: f"{phase}:{plan['plan_hash']}" for phase in PHASES}
                | {"check": f"check:{plan['plan_hash']}", "revoke": f"revoke:{plan['plan_hash']}"},
            }, indent=2))
        elif args.command == "apply":
            plan = load_plan(args.plan.resolve(), root)
            expected = f"{args.phase}:{plan['plan_hash']}"
            if args.confirm != expected:
                raise WorkflowError(f"exact confirmation required: {expected}")
            with consumer_lock(plan["consumer"]["id"]):
                if args.phase == "credential-issue":
                    issue_credential(plan)
                elif args.phase == "credential-deliver":
                    deliver_credential(plan)
                elif args.phase == "registry":
                    require_phase(plan, "credential-deliver")
                    apply_registry(root, plan)
                    mark_phase(plan, "registry")
                else:
                    require_phase(plan, "registry")
                    try:
                        apply_tailscale(root, plan)
                    except WorkflowError as apply_error:
                        rollback_failed_tailscale_activation(root, plan)
                        raise WorkflowError(
                            "Tailscale activation failed; registry and credential were rolled back"
                        ) from apply_error
                    mark_phase(plan, "tailscale")
        elif args.command == "check":
            plan = load_plan(args.plan.resolve(), root)
            expected = f"check:{plan['plan_hash']}"
            if args.confirm != expected:
                raise WorkflowError(f"exact confirmation required: {expected}")
            with consumer_lock(plan["consumer"]["id"]):
                check_consumer(plan)
        else:
            plan = load_plan(args.plan.resolve(), root)
            expected = f"revoke:{plan['plan_hash']}"
            if args.confirm != expected:
                raise WorkflowError(f"exact confirmation required: {expected}")
            with consumer_lock(plan["consumer"]["id"]):
                revoke_consumer(plan)
    except WorkflowError as exc:
        print(f"MimiRemind consumer workflow error: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

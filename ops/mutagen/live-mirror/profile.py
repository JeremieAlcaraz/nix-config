#!/usr/bin/env python3
"""Validate and expose declarative live-mirror profiles without evaluating shell."""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from pathlib import Path
from typing import Any

API_VERSION = "infra.jeremiealcaraz.com/live-mirror/v1"
ID_RE = re.compile(r"^[a-z][a-z0-9-]{1,62}$")
ACCOUNT_RE = re.compile(r"^[a-z_][a-z0-9_-]{0,31}$")
HOST_RE = re.compile(r"^[a-z_][a-z0-9_-]{0,31}@[A-Za-z0-9](?:[A-Za-z0-9.-]{0,251}[A-Za-z0-9.])?$")
LABEL_RE = re.compile(r"^com\.[A-Za-z0-9.-]+\.[a-z][a-z0-9-]+$")
SAFE_REMOTE_PATH_RE = re.compile(r"^/[A-Za-z0-9._/-]+$")
SAFE_MARKER_RE = re.compile(r"^\.[A-Za-z0-9._-]+$")
SAFE_NODE_RE = re.compile(r"^[a-z][a-z0-9-]{0,62}$")

TOP_KEYS = {
    "api_version", "id", "source", "destination", "ownership", "marker",
    "session", "log_directory", "launch_agent", "ignores", "compatibility",
}
NESTED_KEYS = {
    "destination": {"node", "host", "path"},
    "ownership": {"owner", "group"},
    "marker": {"name", "source"},
    "session": {"name", "state_directory"},
    "launch_agent": {"label"},
    "compatibility": {
        "strategy", "legacy_controller", "legacy_state_directory",
        "legacy_session_name", "legacy_launch_agent_label",
    },
}
EXPORT_PATHS = (
    ("id",), ("source",),
    ("destination", "node"), ("destination", "host"), ("destination", "path"),
    ("ownership", "owner"), ("ownership", "group"),
    ("marker", "name"), ("marker", "source"),
    ("session", "name"), ("session", "state_directory"),
    ("log_directory",), ("launch_agent", "label"),
    ("compatibility", "strategy"),
    ("compatibility", "legacy_controller"),
    ("compatibility", "legacy_state_directory"),
    ("compatibility", "legacy_session_name"),
    ("compatibility", "legacy_launch_agent_label"),
)


def fail(message: str) -> None:
    raise ValueError(message)


def require_string(value: Any, field: str, *, nullable: bool = False) -> str:
    if nullable and value is None:
        return ""
    if not isinstance(value, str) or not value:
        fail(f"{field} must be a non-empty string")
    if any(ord(char) < 32 for char in value):
        fail(f"{field} contains control characters")
    return value


def reject_parent(path: str, field: str) -> None:
    if ".." in Path(path).parts:
        fail(f"{field} must not contain '..'")


def expand_local_path(value: str, field: str, *, repo_root: Path) -> str:
    value = require_string(value, field)
    reject_parent(value, field)
    if value.startswith("~/"):
        resolved = Path.home() / value[2:]
    elif value.startswith("/"):
        resolved = Path(value)
    else:
        resolved = repo_root / value
    resolved = Path(os.path.normpath(str(resolved)))
    if str(resolved) == "/":
        fail(f"{field} must not resolve to filesystem root")
    return str(resolved)


def validate(profile: dict[str, Any], *, repo_root: Path) -> None:
    unknown = set(profile) - TOP_KEYS
    missing = TOP_KEYS - set(profile)
    if unknown:
        fail(f"unknown top-level fields: {', '.join(sorted(unknown))}")
    if missing:
        fail(f"missing top-level fields: {', '.join(sorted(missing))}")
    if profile["api_version"] != API_VERSION:
        fail(f"api_version must be {API_VERSION}")

    profile_id = require_string(profile["id"], "id")
    if not ID_RE.fullmatch(profile_id):
        fail("id must be a lowercase kebab-case identifier")

    for section, expected in NESTED_KEYS.items():
        value = profile.get(section)
        if not isinstance(value, dict):
            fail(f"{section} must be an object")
        unknown_nested = set(value) - expected
        missing_nested = expected - set(value)
        if unknown_nested:
            fail(f"unknown {section} fields: {', '.join(sorted(unknown_nested))}")
        if missing_nested:
            fail(f"missing {section} fields: {', '.join(sorted(missing_nested))}")

    source = expand_local_path(profile["source"], "source", repo_root=repo_root)
    if source == str(Path.home()):
        fail("source must not be the home directory")

    destination = profile["destination"]
    node = require_string(destination["node"], "destination.node")
    host = require_string(destination["host"], "destination.host")
    remote_path = require_string(destination["path"], "destination.path")
    if not SAFE_NODE_RE.fullmatch(node):
        fail("destination.node is invalid")
    if not HOST_RE.fullmatch(host):
        fail("destination.host must be a safe user@hostname value")
    if not SAFE_REMOTE_PATH_RE.fullmatch(remote_path) or remote_path == "/":
        fail("destination.path must be a safe absolute non-root path")
    reject_parent(remote_path, "destination.path")

    ownership = profile["ownership"]
    for field in ("owner", "group"):
        value = require_string(ownership[field], f"ownership.{field}")
        if not ACCOUNT_RE.fullmatch(value):
            fail(f"ownership.{field} is invalid")

    marker = profile["marker"]
    marker_name = require_string(marker["name"], "marker.name")
    if not SAFE_MARKER_RE.fullmatch(marker_name) or "/" in marker_name:
        fail("marker.name must be a safe hidden basename")
    expand_local_path(marker["source"], "marker.source", repo_root=repo_root)

    session = profile["session"]
    session_name = require_string(session["name"], "session.name")
    if not ID_RE.fullmatch(session_name):
        fail("session.name must be a lowercase kebab-case identifier")
    state = Path(expand_local_path(session["state_directory"], "session.state_directory", repo_root=repo_root))
    logs = Path(expand_local_path(profile["log_directory"], "log_directory", repo_root=repo_root))
    home = Path.home()
    for path, field, base in (
        (state, "session.state_directory", home / ".local" / "state"),
        (logs, "log_directory", home / ".local" / "log"),
    ):
        if not path.is_relative_to(base):
            fail(f"{field} must stay below {base}")

    label = require_string(profile["launch_agent"]["label"], "launch_agent.label")
    if not LABEL_RE.fullmatch(label) or not label.endswith(f".{profile_id}"):
        fail("launch_agent.label must be a reverse-DNS label ending in the profile id")

    ignores = profile["ignores"]
    if not isinstance(ignores, list):
        fail("ignores must be an array")
    if len(set(map(str, ignores))) != len(ignores):
        fail("ignores must not contain duplicates")
    for index, pattern in enumerate(ignores):
        pattern = require_string(pattern, f"ignores[{index}]")
        # Audited in infra#800: this exact directory is tracked Go source, not
        # runtime storage. No wildcard or descendant negation is permitted:
        # .env, secrets, databases, etc. inside it remain excluded normally.
        if pattern.startswith("!") and pattern != "!/apps/kiwifs/internal/storage":
            fail("profile ignores must not negate mandatory common exclusions")
        reject_parent(pattern, f"ignores[{index}]")

    compatibility = profile["compatibility"]
    strategy = require_string(compatibility["strategy"], "compatibility.strategy")
    if strategy not in {"new", "reuse", "replace"}:
        fail("compatibility.strategy must be 'new', 'reuse' or 'replace'")
    legacy_fields = (
        "legacy_controller", "legacy_state_directory", "legacy_session_name",
        "legacy_launch_agent_label",
    )
    legacy_values = {
        field: require_string(compatibility[field], f"compatibility.{field}", nullable=True)
        for field in legacy_fields
    }
    if strategy == "new" and any(legacy_values.values()):
        fail("new profiles must not declare legacy compatibility values")
    if strategy in {"reuse", "replace"}:
        if not all(legacy_values.values()):
            fail(f"{strategy} profiles require every legacy compatibility value")
        legacy_state = expand_local_path(
            legacy_values["legacy_state_directory"],
            "compatibility.legacy_state_directory",
            repo_root=repo_root,
        )
        if not Path(legacy_state).is_relative_to(home / ".local" / "state"):
            fail(f"compatibility.legacy_state_directory must stay below {home / '.local' / 'state'}")
        if legacy_values["legacy_session_name"] != session_name:
            fail(f"{strategy} profiles must preserve the exact legacy session name")
        if legacy_values["legacy_launch_agent_label"] != label:
            fail(f"{strategy} profiles must preserve the exact legacy LaunchAgent label")
        if strategy == "reuse" and legacy_state != str(state):
            fail("reuse profiles must preserve the exact legacy state directory")
        if strategy == "replace" and legacy_state == str(state):
            fail("replace profiles require a new isolated state directory for reversible rollback")
        expand_local_path(
            legacy_values["legacy_controller"],
            "compatibility.legacy_controller",
            repo_root=repo_root,
        )


def load(path: Path, *, repo_root: Path) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text())
    except (OSError, json.JSONDecodeError) as error:
        fail(f"cannot read profile {path}: {error}")
    if not isinstance(value, dict):
        fail("profile root must be an object")
    validate(value, repo_root=repo_root)
    return value


def nested(profile: dict[str, Any], path: tuple[str, ...]) -> Any:
    value: Any = profile
    for component in path:
        value = value[component]
    return value


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=("validate", "export", "ignores"))
    parser.add_argument("profile", type=Path)
    parser.add_argument("--repo-root", type=Path, required=True)
    parser.add_argument("--common-ignores", type=Path)
    args = parser.parse_args()
    repo_root = args.repo_root.resolve()
    try:
        profile = load(args.profile.resolve(), repo_root=repo_root)
        if args.command == "validate":
            print(f"live-mirror profile OK: {profile['id']}")
        elif args.command == "export":
            for path in EXPORT_PATHS:
                value = nested(profile, path)
                if value is None:
                    value = ""
                if path in {
                    ("source",), ("marker", "source"),
                    ("session", "state_directory"), ("log_directory",),
                    ("compatibility", "legacy_controller"),
                    ("compatibility", "legacy_state_directory"),
                } and value:
                    value = expand_local_path(str(value), ".".join(path), repo_root=repo_root)
                print(value)
        else:
            if args.common_ignores is None:
                fail("--common-ignores is required for ignores")
            common = [
                line.strip() for line in args.common_ignores.read_text().splitlines()
                if line.strip() and not line.lstrip().startswith("#")
            ]
            for pattern in common + profile["ignores"]:
                print(pattern)
    except (OSError, ValueError) as error:
        print(f"live-mirror profile error: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

#!/usr/bin/env python3
"""Offline guardrails for the repository's host-first entry-point architecture."""

from __future__ import annotations

import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def tracked_files() -> list[str]:
    result = subprocess.run(
        ["git", "ls-files"], cwd=ROOT, check=True, capture_output=True, text=True
    )
    return result.stdout.splitlines()


def require(condition: bool, message: str) -> None:
    if not condition:
        raise AssertionError(message)


def main() -> None:
    files = tracked_files()
    root_files = {path for path in files if "/" not in path}
    allowed_root_files = {
        ".gitignore",
        ".sops.yaml",
        "AGENTS.md",
        "README.md",
        "flake.lock",
        "flake.nix",
        "justfile",
    }

    require(
        root_files <= allowed_root_files,
        "unexpected tracked root files: " + ", ".join(sorted(root_files - allowed_root_files)),
    )

    for obsolete in ("config.nix", "shell.nix", "scripts/deploy-proxmox.nix"):
        require(obsolete not in files, f"obsolete Nix-wide entry point returned: {obsolete}")

    require(not (ROOT / "modules").exists(), "shared Nix modules must live under nix/modules")
    require(not (ROOT / "home").exists(), "Home Manager configuration must live under nix/home")

    flake = (ROOT / "flake.nix").read_text()
    require(len(flake.splitlines()) <= 60, "flake.nix must remain a small facade")
    require(
        "outputs = inputs: import ./nix/outputs.nix inputs;" in flake,
        "flake.nix must delegate output construction to nix/outputs.nix",
    )
    require("multi-runtime infrastructure" in flake, "flake description must reflect repository scope")

    for required in (
        "nix/outputs.nix",
        "nix/dev-shell.nix",
        "nix/modules/monitoring/node-exporter.nix",
        "nix/home/marigold.nix",
        "hosts/myosotis/monitoring-targets.nix",
        "docs/concepts/repository-architecture.md",
    ):
        require((ROOT / required).is_file(), f"missing architecture file: {required}")

    project_config_users = []
    for path in ROOT.rglob("*.nix"):
        if ".git" in path.parts:
            continue
        if "projectConfig" in path.read_text():
            project_config_users.append(str(path.relative_to(ROOT)))
    require(
        not project_config_users,
        "projectConfig reintroduced in active Nix files: " + ", ".join(project_config_users),
    )

    readme = (ROOT / "README.md").read_text()
    for phrase in ("host-first", "inventory-first", "multi-runtime", "justfile", "hosts/<host>/inventory.yaml"):
        require(phrase in readme, f"README must document architecture phrase: {phrase}")

    print("repository architecture guardrails passed")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Reject retired inventory paths while preserving explicit compatibility evidence."""

from __future__ import annotations

import argparse
import fnmatch
import json
import re
import subprocess
import sys
from pathlib import Path
from typing import Iterable


def tracked_files(root: Path) -> Iterable[Path]:
    if not (root / ".git").exists():
        yield from (path for path in root.rglob("*") if path.is_file())
        return
    result = subprocess.run(
        ["git", "-C", str(root), "ls-files", "-z"], check=True, capture_output=True
    )
    for value in result.stdout.split(b"\0"):
        if value:
            yield root / value.decode()


def allowed(relative: str, patterns: list[str]) -> bool:
    return any(fnmatch.fnmatch(relative, pattern) for pattern in patterns)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--config", type=Path)
    args = parser.parse_args()
    root = args.root.resolve()
    config_path = args.config or root / "scripts/inventory/obsolete-paths.json"
    try:
        config = json.loads(config_path.read_text())
        allowed_files = list(config.get("allowed_files") or [])
        allowed_directory_names = set(config.get("allowed_directory_names") or [])
        failures: list[str] = []

        apps_root = root / "hosts/daisy/apps"
        if apps_root.exists():
            for child in sorted(apps_root.iterdir()):
                if child.is_dir() and child.name not in allowed_directory_names:
                    failures.append(f"obsolete nested Daisy app directory: {child.relative_to(root)}")
                if child.name == "inventory.yaml":
                    failures.append(f"obsolete nested Daisy inventory: {child.relative_to(root)}")

        compiled = [(item["id"], re.compile(item["pattern"])) for item in config.get("forbidden_references") or []]
        for path in tracked_files(root):
            relative = path.relative_to(root).as_posix()
            if allowed(relative, allowed_files) or not path.is_file():
                continue
            try:
                text = path.read_text()
            except (UnicodeDecodeError, OSError):
                continue
            for identifier, pattern in compiled:
                for match in pattern.finditer(text):
                    line = text.count("\n", 0, match.start()) + 1
                    failures.append(f"{relative}:{line}: obsolete reference [{identifier}]: {match.group(0)}")

        if failures:
            print("obsolete path guard failed:", file=sys.stderr)
            for failure in failures:
                print(f"- {failure}", file=sys.stderr)
            return 1
        print("obsolete path guard passed: no retired host or nested Daisy paths")
    except (OSError, KeyError, ValueError, json.JSONDecodeError, subprocess.CalledProcessError) as error:
        print(f"obsolete path guard failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

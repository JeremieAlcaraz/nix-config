#!/usr/bin/env python3
"""Validate package-manager pins for the five Mimibook workspace projects."""
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])
expected = f"pnpm@{sys.argv[2]}"
for relative in (
    "package.json",
    "packages/book-project/package.json",
    "apps/book-cover/package.json",
    "apps/book-pdf-review/chat/package.json",
    "apps/book-pdf-review/webapp/package.json",
):
    actual = json.loads((root / relative).read_text()).get("packageManager")
    if actual != expected:
        raise SystemExit(f"{relative}: expected packageManager {expected}, got {actual}")
print(f"Mimibook workspace package-manager pins match {expected}")

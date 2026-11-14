#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OBSOLETE="$ROOT/scripts/inventory/check-obsolete-paths.py"
GENERATOR="$ROOT/scripts/inventory/generate-fleet-index.py"

fail() { echo "inventory guardrail test failed: $*" >&2; exit 1; }

python3 "$OBSOLETE" --root "$ROOT" >/dev/null

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fixture="$tmp/obsolete"
mkdir -p "$fixture/scripts/inventory" "$fixture/docs/history/audits" "$fixture/active"
cp "$ROOT/scripts/inventory/obsolete-paths.json" "$fixture/scripts/inventory/obsolete-paths.json"
printf 'historical hosts/daisy/apps/mimifit evidence\n' > "$fixture/docs/history/audits/2026-07-20-fleet-audit.md"
python3 "$OBSOLETE" --root "$fixture" >/dev/null || fail "historical allow-list was rejected"

printf 'source=hosts/daisy/apps/mimifit/inventory.yaml\n' > "$fixture/active/config.txt"
if python3 "$OBSOLETE" --root "$fixture" >/dev/null 2>&1; then
  fail "active nested Daisy reference was accepted"
fi
rm "$fixture/active/config.txt"
mkdir -p "$fixture/hosts/daisy/apps/mimifit"
if python3 "$OBSOLETE" --root "$fixture" >/dev/null 2>&1; then
  fail "nested Daisy app directory was accepted"
fi

fleet="$tmp/fleet"
mkdir -p "$fleet/hosts"
cp "$ROOT/hosts/README.md" "$ROOT/hosts/fleet.json" "$fleet/hosts/"
while IFS= read -r inventory; do
  relative="${inventory#"$ROOT/"}"
  mkdir -p "$fleet/$(dirname "$relative")"
  cp "$inventory" "$fleet/$relative"
done < <(find "$ROOT/hosts" -mindepth 2 -maxdepth 2 -name inventory.yaml | sort)
python3 - "$fleet/hosts/acacia/inventory.yaml" <<'PY'
import json, sys
path = sys.argv[1]
data = json.load(open(path))
data["metadata"]["description"] += " deliberate drift"
open(path, "w").write(json.dumps(data, indent=2) + "\n")
PY
if python3 "$GENERATOR" --root "$fleet" --check >/dev/null 2>&1; then
  fail "stale generated fleet index was accepted"
fi

for recipe in \
  daisy-app-new daisy-app-check daisy-app-apply daisy-app-logs \
  daisy-app-restic-install daisy-app-restic-status; do
  grep -q "^${recipe} " "$ROOT/justfile" || fail "missing compatibility recipe: $recipe"
done

if grep -En '\b(ssh|pvesh|pct|qm|tailscale|ntn|nix)\b' "$ROOT/scripts/inventory/run-guardrails.sh"; then
  fail "offline guardrail runner contains a live/runtime command"
fi

printf 'inventory guardrail mutation tests passed\n'

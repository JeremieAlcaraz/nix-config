#!/usr/bin/env bash
# shellcheck disable=SC2088 # Profile values deliberately preserve a literal ~/ prefix.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BLUEBELL="$ROOT/hosts/bluebell/services/content"
BLUEBELL_LEGACY="$BLUEBELL/rollback/content-dev"
MARIGOLD="$ROOT/hosts/marigold/services/content-sync"
MARIGOLD_LEGACY="$MARIGOLD/legacy/content-dev-sync"
PROFILE="$MARIGOLD_LEGACY/live-mirror.json"
SHARED="$ROOT/ops/mutagen/live-mirror"
MARKER="$BLUEBELL_LEGACY/.CONTENT_DEV_MUTAGEN_MIRROR"
fail() { echo "content legacy layout test failed: $*" >&2; exit 1; }

[[ ! -e "$ROOT/hosts/bluebell/services/content-dev" ]] || fail "legacy Bluebell runtime remains a top-level service"
[[ ! -e "$ROOT/hosts/marigold/services/content-dev-sync" ]] || fail "legacy Marigold profile remains a top-level service"

for file in \
  "$BLUEBELL_LEGACY/README.md" \
  "$BLUEBELL_LEGACY/content-dev.service" \
  "$BLUEBELL_LEGACY/content-dev.conf" \
  "$MARIGOLD_LEGACY/README.md" \
  "$PROFILE" \
  "$MARKER"; do
  [[ -f "$file" ]] || fail "missing archived contract file: $file"
done

[[ "$(yq -r '.spec.workloads[] | select(.name == "content") | .runtime' "$ROOT/hosts/azalea/inventory.yaml")" == none ]] || fail "Azalea archive is not declared with runtime none"
[[ "$(yq -r '.spec.workloads[] | select(.name == "content") | .source' "$ROOT/hosts/azalea/inventory.yaml")" == services/content ]] || fail "Azalea archive source drift"
[[ "$(yq -r '.spec.workloads[] | select(.name == "content") | .source' "$ROOT/hosts/bluebell/inventory.yaml")" == services/content ]] || fail "Bluebell canonical workload drift"
[[ "$(jq -r '.spec.workloads[] | select(.name == "content-sync") | .source' "$ROOT/hosts/marigold/inventory.yaml")" == services/content-sync ]] || fail "Marigold canonical workload drift"
[[ "$(jq '[.spec.workloads[] | select(.name == "content-dev-sync")] | length' "$ROOT/hosts/marigold/inventory.yaml")" == 0 ]] || fail "historical mirror is declared as active"

"$SHARED/profile.py" validate "$PROFILE" --repo-root "$ROOT" >/dev/null
[[ "$(jq -r '.id' "$PROFILE")" == content-dev-sync ]] || fail "historical profile id drift"
[[ "$(jq -r '.source' "$PROFILE")" == '~/code/j12zcontent' ]] || fail "historical alpha drift"
[[ "$(jq -r '.marker.source' "$PROFILE")" == hosts/bluebell/services/content/rollback/content-dev/.CONTENT_DEV_MUTAGEN_MIRROR ]] || fail "archived marker path drift"
[[ "$(jq -r '.session.name' "$PROFILE")" == j12z-content-bluebell ]] || fail "historical session drift"
[[ "$(jq -r '.session.state_directory' "$PROFILE")" == '~/.local/state/live-mirror/content-dev-sync' ]] || fail "historical state drift"
[[ "$(jq -r '.launch_agent.label' "$PROFILE")" == com.j12z.content-dev-sync ]] || fail "historical LaunchAgent drift"

grep -Fq 'RUNTIME MIRROR — DO NOT EDIT HERE' "$MARKER" || fail "legacy marker warning missing"
grep -Fq 'Archived, not an inventory workload' "$MARIGOLD_LEGACY/README.md" || fail "Marigold archive status missing"
grep -Fq 'Not an inventory workload' "$BLUEBELL_LEGACY/README.md" || fail "Bluebell archive status missing"

for script in "$BLUEBELL_LEGACY"/*.sh; do
  bash -n "$script"
done

for recipe in apply start status monitor flush pause resume smoke check stop launchd-check; do
  if rg -q "^content-dev-sync-${recipe}" "$ROOT/justfile"; then
    fail "unsafe historical writer recipe remains: content-dev-sync-$recipe"
  fi
done
rg -q '^content-legacy-contract-test:' "$ROOT/justfile" || fail "offline archive test recipe missing"

fake="$(mktemp -d)"
trap 'rm -rf "$fake"' EXIT
mkdir -p "$fake/home"
HOME="$fake/home" "$SHARED/apply.sh" "$PROFILE" dry-run >/dev/null
HOME="$fake/home" "$SHARED/launchd.sh" "$PROFILE" dry-run >/dev/null
[[ ! -e "$fake/home/.local/libexec/live-mirror" ]] || fail "dry-run installed Mutagen"
[[ ! -e "$fake/home/Library/LaunchAgents" ]] || fail "dry-run installed a LaunchAgent"

printf 'Content legacy layout test passed: retired Azalea declared, Bluebell/Marigold archives nested, historical writers unavailable\n'

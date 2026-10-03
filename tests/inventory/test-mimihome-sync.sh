#!/usr/bin/env bash
# shellcheck disable=SC2088 # Profile values deliberately preserve a literal ~/ prefix.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVICE="$ROOT/hosts/marigold/services/mimihome-sync"
PROFILE="$SERVICE/live-mirror.json"
SHARED="$ROOT/ops/mutagen/live-mirror"
TARGET="$ROOT/hosts/heather/services/mimihome"
MARKER="$TARGET/.MIMIHOME_MUTAGEN_MIRROR"
fail() { echo "mimihome-sync test failed: $*" >&2; exit 1; }

for file in "$PROFILE" "$SERVICE/README.md" "$MARKER" \
  "$TARGET/prepare-mirror.sh" "$ROOT/hosts/heather/scripts/prepare-live.sh"; do
  [[ -f "$file" ]] || fail "missing contract file: $file"
done
find "$SERVICE" -maxdepth 1 -type f | grep -Eq '/(apply|bootstrap|check|install-launchd|mimihome-sync)\.sh$' && fail "profile duplicated the shared controller"

"$SHARED/profile.py" validate "$PROFILE" --repo-root "$ROOT" >/dev/null
[[ "$(jq -r '.id' "$PROFILE")" == mimihome-sync ]] || fail "profile id drift"
[[ "$(jq -r '.source' "$PROFILE")" == '~/code/mimihome' ]] || fail "alpha drift"
[[ "$(jq -r '.destination.host + ":" + .destination.path' "$PROFILE")" == 'root@host.tailnet.example.:/srv/mimihome/repo' ]] || fail "beta drift"
[[ "$(jq -r '.ownership.owner + ":" + .ownership.group' "$PROFILE")" == mimihome:mimihome ]] || fail "beta ownership drift"
[[ "$(jq -r '.marker.name' "$PROFILE")" == .MIMIHOME_MUTAGEN_MIRROR ]] || fail "marker drift"
[[ "$(jq -r '.session.name' "$PROFILE")" == mimihome-heather ]] || fail "session drift"
[[ "$(jq -r '.session.state_directory' "$PROFILE")" == '~/.local/state/live-mirror/mimihome-sync' ]] || fail "state isolation drift"
[[ "$(jq -r '.log_directory' "$PROFILE")" == '~/.local/log/live-mirror/mimihome-sync' ]] || fail "log isolation drift"
[[ "$(jq -r '.launch_agent.label' "$PROFILE")" == com.jeremiealcaraz.live-mirror.mimihome-sync ]] || fail "LaunchAgent drift"
[[ "$(jq -r '.compatibility.strategy' "$PROFILE")" == new ]] || fail "new mirror must not claim legacy compatibility"

for ignore in .MIMIHOME_MUTAGEN_MIRROR pocketbase model-api-key 'mimihome-pocketbase-*.tar.gz' 'mimihome-pocketbase-*.tar.gz.sha256'; do
  jq -e --arg ignore "$ignore" '.ignores | index($ignore) != null' "$PROFILE" >/dev/null || fail "profile ignore missing: $ignore"
done
merged_ignores="$("$SHARED/profile.py" ignores "$PROFILE" --repo-root "$ROOT" --common-ignores "$SHARED/common-ignores.txt")"
for ignore in .git .env '.env.*' node_modules secrets credentials.json auth.json var .bin dist build logs pb_data '*.sqlite'; do
  grep -Fxq "$ignore" <<<"$merged_ignores" || fail "mandatory merged ignore missing: $ignore"
done
if grep -Fxq pb_migrations <<<"$merged_ignores"; then fail "PocketBase migrations must remain source code"; fi
grep -Fxq '/data' <<<"$merged_ignores" || fail "root application data ignore missing"
if grep -Fxq data <<<"$merged_ignores"; then fail "generic data ignore would hide tracked source data"; fi

grep -Fq 'RUNTIME MIRROR — DO NOT EDIT HERE' "$MARKER" || fail "marker warning missing"
grep -Fq '/var/lib/mimihome' "$MARKER" || fail "marker does not protect durable data boundary"
grep -Fq '/var/cache/mimihome' "$MARKER" || fail "marker does not protect cache boundary"
grep -Fq 'never commits or pushes Git changes' "$MARKER" || fail "marker lacks Git authority warning"

[[ "$(jq -r '.spec.workloads[] | select(.name=="mimihome-sync") | .source' "$ROOT/hosts/marigold/inventory.yaml")" == services/mimihome-sync ]] || fail "Marigold workload missing"
[[ "$(jq -r '.spec.workloads[] | select(.name=="mimihome-sync") | .runtime' "$ROOT/hosts/marigold/inventory.yaml")" == native-launchd ]] || fail "Marigold workload runtime drift"
for path in /srv/mimihome/repo /var/lib/mimihome /var/cache/mimihome; do
  [[ "$(yq -r '.spec.workloads[] | select(.name=="mimihome") | .data_paths[]' "$ROOT/hosts/heather/inventory.yaml" | grep -Fxc "$path")" == 1 ]] || fail "Heather boundary missing: $path"
done

fake="$(mktemp -d)"
trap 'rm -rf "$fake"' EXIT
mkdir -p "$fake/home"
HOME="$fake/home" "$SHARED/apply.sh" "$PROFILE" dry-run >/dev/null
HOME="$fake/home" "$SHARED/launchd.sh" "$PROFILE" dry-run >/dev/null
HOME="$fake/home" "$ROOT/hosts/heather/scripts/prepare-live.sh" dry-run >/dev/null
[[ ! -e "$fake/home/.local/libexec/live-mirror" ]] || fail "dry-run installed Mutagen"
[[ ! -e "$fake/home/Library/LaunchAgents" ]] || fail "dry-run installed LaunchAgent"
python3 -c 'import plistlib, sys; plistlib.load(open(sys.argv[1], "rb"))' "$SHARED/com.jeremiealcaraz.live-mirror.plist.template"

for recipe in validate apply start status monitor flush pause resume smoke check stop launchd-check test; do
  rg -q "^mimihome-sync-${recipe}" "$ROOT/justfile" || fail "missing just recipe: $recipe"
done
rg -q '^mimihome-live-prepare' "$ROOT/justfile" || fail "missing just recipe: live-prepare"
for recipe in apply start status monitor flush pause resume smoke check stop launchd-check; do
  block="$(awk -v name="mimihome-sync-${recipe}" '$0 ~ "^" name {capture=1} capture {print; if (capture && /^$/) exit}' "$ROOT/justfile")"
  grep -Fq 'ops/mutagen/live-mirror/' <<<"$block" || fail "recipe does not delegate to shared engine: $recipe"
done

if rg -n 'terminate|reset|git (commit|push)' "$SERVICE" --glob '!README.md' >/dev/null; then
  fail "profile exposes a destructive or Git mutation path"
fi
printf 'mimihome-sync tests: thin profile, isolation, sensitive exclusions, marker, inventory, dry-runs and shared recipes passed\n'

#!/usr/bin/env bash
# shellcheck disable=SC2088 # Profile values deliberately preserve a literal ~/ prefix.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVICE="$ROOT/hosts/marigold/services/mimijob-sync"
PROFILE="$SERVICE/live-mirror.json"
SHARED="$ROOT/ops/mutagen/live-mirror"
TARGET="$ROOT/hosts/jonquil/services/mimijob"
MARKER="$TARGET/.MIMIJOB_MUTAGEN_MIRROR"
fail() { echo "mimijob-sync test failed: $*" >&2; exit 1; }

for file in "$PROFILE" "$SERVICE/README.md" "$MARKER" \
  "$TARGET/prepare-mirror.sh" "$ROOT/hosts/jonquil/scripts/prepare-live.sh"; do
  [[ -f "$file" ]] || fail "missing contract file: $file"
done
find "$SERVICE" -maxdepth 1 -type f | grep -Eq '/(apply|bootstrap|check|install-launchd|mimijob-sync)\.sh$' && fail "profile duplicated the shared controller"

"$SHARED/profile.py" validate "$PROFILE" --repo-root "$ROOT" >/dev/null
[[ "$(jq -r '.id' "$PROFILE")" == mimijob-sync ]] || fail "profile id drift"
[[ "$(jq -r '.source' "$PROFILE")" == '~/code/mimijob' ]] || fail "alpha drift"
[[ "$(jq -r '.destination.host + ":" + .destination.path' "$PROFILE")" == 'root@host.tailnet.example.:/srv/mimijob/repo' ]] || fail "beta drift"
[[ "$(jq -r '.ownership.owner + ":" + .ownership.group' "$PROFILE")" == mimijob:mimijob ]] || fail "beta ownership drift"
[[ "$(jq -r '.marker.name' "$PROFILE")" == .MIMIJOB_MUTAGEN_MIRROR ]] || fail "marker drift"
[[ "$(jq -r '.session.name' "$PROFILE")" == mimijob-jonquil ]] || fail "session drift"
[[ "$(jq -r '.session.state_directory' "$PROFILE")" == '~/.local/state/live-mirror/mimijob-sync' ]] || fail "state isolation drift"
[[ "$(jq -r '.log_directory' "$PROFILE")" == '~/.local/log/live-mirror/mimijob-sync' ]] || fail "log isolation drift"
[[ "$(jq -r '.launch_agent.label' "$PROFILE")" == com.jeremiealcaraz.live-mirror.mimijob-sync ]] || fail "LaunchAgent drift"
[[ "$(jq -r '.compatibility.strategy' "$PROFILE")" == new ]] || fail "new mirror must not claim legacy compatibility"

for ignore in .MIMIJOB_MUTAGEN_MIRROR .pi/agent pocketbase model-api-key \
  'mimijob-pocketbase-*.tar.gz' 'mimijob-pocketbase-*.tar.gz.manifest.json' 'mimijob-pocketbase-*.tar.gz.sha256'; do
  jq -e --arg ignore "$ignore" '.ignores | index($ignore) != null' "$PROFILE" >/dev/null || fail "profile ignore missing: $ignore"
done
merged_ignores="$("$SHARED/profile.py" ignores "$PROFILE" --repo-root "$ROOT" --common-ignores "$SHARED/common-ignores.txt")"
for ignore in .git .env '.env.*' node_modules secrets credentials.json auth.json var .bin dist build logs pb_data '*.sqlite'; do
  grep -Fxq "$ignore" <<<"$merged_ignores" || fail "mandatory merged ignore missing: $ignore"
done
if grep -Fxq pb_migrations <<<"$merged_ignores"; then fail "PocketBase migrations must remain source code"; fi
grep -Fxq '/data' <<<"$merged_ignores" || fail "root application data ignore missing"
if grep -Fxq data <<<"$merged_ignores"; then fail "generic data ignore would hide tracked source data"; fi

for warning in 'RUNTIME MIRROR — DO NOT EDIT HERE' '/var/lib/mimijob' '/var/cache/mimijob' 'never commits or pushes Git changes'; do
  grep -Fq "$warning" "$MARKER" || fail "marker warning missing: $warning"
done

[[ "$(jq -r '.spec.workloads[] | select(.name=="mimijob-sync") | .source' "$ROOT/hosts/marigold/inventory.yaml")" == services/mimijob-sync ]] || fail "Marigold workload missing"
[[ "$(jq -r '.spec.workloads[] | select(.name=="mimijob-sync") | .runtime' "$ROOT/hosts/marigold/inventory.yaml")" == native-launchd ]] || fail "Marigold workload runtime drift"
for path in /srv/mimijob/repo /var/lib/mimijob /var/cache/mimijob; do
  [[ "$(yq -r '.spec.workloads[] | select(.name=="mimijob") | .data_paths[]' "$ROOT/hosts/jonquil/inventory.yaml" | grep -Fxc "$path")" == 1 ]] || fail "Jonquil boundary missing: $path"
done

fake="$(mktemp -d)"
trap 'rm -rf "$fake"' EXIT
mkdir -p "$fake/home"
HOME="$fake/home" "$SHARED/apply.sh" "$PROFILE" dry-run >/dev/null
HOME="$fake/home" "$SHARED/launchd.sh" "$PROFILE" dry-run >/dev/null
HOME="$fake/home" "$ROOT/hosts/jonquil/scripts/prepare-live.sh" dry-run >/dev/null
[[ ! -e "$fake/home/.local/libexec/live-mirror" ]] || fail "dry-run installed Mutagen"
[[ ! -e "$fake/home/Library/LaunchAgents" ]] || fail "dry-run installed LaunchAgent"
python3 -c 'import plistlib, sys; plistlib.load(open(sys.argv[1], "rb"))' "$SHARED/com.jeremiealcaraz.live-mirror.plist.template"

for recipe in validate apply start status monitor flush pause resume smoke check stop launchd-check test; do
  rg -q "^mimijob-sync-${recipe}" "$ROOT/justfile" || fail "missing just recipe: $recipe"
done
rg -q '^mimijob-live-prepare' "$ROOT/justfile" || fail "missing just recipe: live-prepare"
for recipe in apply start status monitor flush pause resume smoke check stop launchd-check; do
  block="$(awk -v name="mimijob-sync-${recipe}" '$0 ~ "^" name {capture=1} capture {print; if (capture && /^$/) exit}' "$ROOT/justfile")"
  grep -Fq 'ops/mutagen/live-mirror/' <<<"$block" || fail "recipe does not delegate to shared engine: $recipe"
done

if rg -n 'terminate|reset|git (commit|push)' "$SERVICE" --glob '!README.md' >/dev/null; then
  fail "profile exposes a destructive or Git mutation path"
fi
printf 'mimijob-sync tests: thin profile, isolation, sensitive exclusions, marker, inventory, dry-runs and shared recipes passed\n'

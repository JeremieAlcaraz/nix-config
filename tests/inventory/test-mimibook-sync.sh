#!/usr/bin/env bash
# shellcheck disable=SC2088 # Profile values deliberately preserve a literal ~/ prefix.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVICE="$ROOT/hosts/marigold/services/mimibook-sync"
PROFILE="$SERVICE/live-mirror.json"
SHARED="$ROOT/ops/mutagen/live-mirror"
MARKER="$ROOT/hosts/buttercup/services/mimibook/.MIMIBOOK_MUTAGEN_MIRROR"
PREPARE="$ROOT/hosts/buttercup/scripts/prepare-live.sh"
fail() { echo "mimibook-sync test failed: $*" >&2; exit 1; }

for file in "$PROFILE" "$SERVICE/README.md" "$MARKER" "$PREPARE"; do
  [[ -f "$file" ]] || fail "missing migration contract file: $file"
done
for duplicate in \
  apply.sh bootstrap.sh check.sh mimibook-sync.sh install-launchd.sh \
  com.jeremiealcaraz.mimibook-sync.plist.template runtime-versions.env openssh/ssh openssh/scp; do
  [[ ! -e "$SERVICE/$duplicate" ]] || fail "legacy controller duplication remains: $duplicate"
done

[[ "$(jq -r '.spec.workloads[] | select(.name=="mimibook-sync") | .runtime' "$ROOT/hosts/marigold/inventory.yaml")" == native-launchd ]] || fail "Marigold workload is not native-launchd"
grep -Fq 'RUNTIME MIRROR — DO NOT EDIT HERE' "$MARKER" || fail "mirror marker warning missing"
grep -Fq 'never commits or pushes Git changes' "$MARKER" || fail "Git authority warning missing"
"$SHARED/profile.py" validate "$PROFILE" --repo-root "$ROOT" >/dev/null

[[ "$(jq -r '.id' "$PROFILE")" == mimibook-sync ]] || fail "profile id drift"
[[ "$(jq -r '.source' "$PROFILE")" == '~/code/mimibook' ]] || fail "alpha drift"
[[ "$(jq -r '.destination.host + ":" + .destination.path' "$PROFILE")" == 'root@host.tailnet.example.:/srv/mimibook/repo' ]] || fail "beta drift"
[[ "$(jq -r '.ownership.owner + ":" + .ownership.group' "$PROFILE")" == mimibook:mimibook ]] || fail "beta ownership drift"
[[ "$(jq -r '.marker.name' "$PROFILE")" == .MIMIBOOK_MUTAGEN_MIRROR ]] || fail "marker drift"
[[ "$(jq -r '.session.name' "$PROFILE")" == mimibook-buttercup ]] || fail "session name drift"
[[ "$(jq -r '.session.state_directory' "$PROFILE")" == '~/.local/state/live-mirror/mimibook-sync' ]] || fail "shared state drift"
[[ "$(jq -r '.log_directory' "$PROFILE")" == '~/.local/log/mimibook-sync' ]] || fail "log isolation drift"
[[ "$(jq -r '.launch_agent.label' "$PROFILE")" == com.jeremiealcaraz.mimibook-sync ]] || fail "LaunchAgent label drift"
[[ "$(jq -r '.compatibility.strategy' "$PROFILE")" == replace ]] || fail "migration must preserve the legacy state through replacement"
[[ "$(jq -r '.compatibility.legacy_state_directory' "$PROFILE")" == '~/.local/state/mimibook-sync' ]] || fail "rollback state drift"
[[ "$(jq -r '.compatibility.legacy_session_name' "$PROFILE")" == mimibook-buttercup ]] || fail "legacy session drift"
[[ "$(jq -r '.compatibility.legacy_launch_agent_label' "$PROFILE")" == com.jeremiealcaraz.mimibook-sync ]] || fail "legacy LaunchAgent drift"

for ignore in .MIMIBOOK_MUTAGEN_MIRROR dist-cli /apps/book-pdf-review/public /apps/book-pdf-review/public-webapp /apps/book-cover/dist /apps/book-cover/dist-cli /build /target; do
  jq -e --arg ignore "$ignore" '.ignores | index($ignore) != null' "$PROFILE" >/dev/null || fail "profile ignore missing: $ignore"
done
merged_ignores="$("$SHARED/profile.py" ignores "$PROFILE" --repo-root "$ROOT" --common-ignores "$SHARED/common-ignores.txt")"
for ignore in .git .env node_modules secrets logs pb_data '*.sqlite' dist-cli /apps/book-pdf-review/public; do
  grep -Fxq "$ignore" <<<"$merged_ignores" || fail "merged ignore missing: $ignore"
done

fake="$(mktemp -d)"
trap 'rm -rf "$fake"' EXIT
mkdir -p "$fake/home"
HOME="$fake/home" "$SHARED/apply.sh" "$PROFILE" dry-run >/dev/null
HOME="$fake/home" "$SHARED/launchd.sh" "$PROFILE" dry-run >/dev/null
"$PREPARE" dry-run >/dev/null
[[ ! -e "$fake/home/.local/libexec/live-mirror" ]] || fail "dry-run installed Mutagen"
[[ ! -e "$fake/home/Library/LaunchAgents" ]] || fail "dry-run installed LaunchAgent"
python3 -c 'import plistlib, sys; plistlib.load(open(sys.argv[1], "rb"))' "$SHARED/com.jeremiealcaraz.live-mirror.plist.template"

for recipe in validate apply start status monitor flush pause resume smoke check stop launchd-check test; do
  rg -q "^mimibook-sync-${recipe}" "$ROOT/justfile" || fail "missing just recipe: $recipe"
done
for recipe in apply start status monitor flush pause resume smoke check stop launchd-check; do
  block="$(awk -v name="mimibook-sync-${recipe}" '$0 ~ "^" name {capture=1} capture {print; if (capture && /^$/) exit}' "$ROOT/justfile")"
  grep -Fq 'ops/mutagen/live-mirror/' <<<"$block" || fail "recipe does not delegate to shared engine: $recipe"
done

printf 'mimibook-sync tests: migration profile, shared recipes, exclusions, rollback identity and dry-runs passed\n'

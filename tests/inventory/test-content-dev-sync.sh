#!/usr/bin/env bash
# shellcheck disable=SC2088 # Profile values deliberately preserve a literal ~/ prefix.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVICE="$ROOT/hosts/marigold/services/content-dev-sync"
PROFILE="$SERVICE/live-mirror.json"
SHARED="$ROOT/ops/mutagen/live-mirror"
MARKER="$ROOT/hosts/bluebell/services/content-dev/.CONTENT_DEV_MUTAGEN_MIRROR"
fail() { echo "content-dev-sync test failed: $*" >&2; exit 1; }

for file in "$PROFILE" "$SERVICE/README.md" "$MARKER" "$ROOT/docs/J12Z_BLUEBELL_MUTAGEN.md"; do
  [[ -f "$file" ]] || fail "missing contract file: $file"
done
for duplicate in \
  apply.sh bootstrap.sh check.sh content-dev-sync.sh install-launchd.sh \
  com.j12z.content-dev-sync.plist.template runtime-versions.env openssh/ssh openssh/scp; do
  [[ ! -e "$SERVICE/$duplicate" ]] || fail "legacy controller duplication remains: $duplicate"
done

[[ "$(jq -r '.spec.workloads[] | select(.name=="content-dev-sync") | .runtime' "$ROOT/hosts/marigold/inventory.yaml")" == native-launchd ]] || fail "Marigold workload is not native-launchd"
grep -Fq 'RUNTIME MIRROR — DO NOT EDIT HERE' "$MARKER" || fail "mirror marker warning missing"
"$SHARED/profile.py" validate "$PROFILE" --repo-root "$ROOT" >/dev/null

[[ "$(jq -r '.id' "$PROFILE")" == content-dev-sync ]] || fail "profile id drift"
[[ "$(jq -r '.source' "$PROFILE")" == '~/code/j12zcontent' ]] || fail "alpha drift"
[[ "$(jq -r '.destination.host + ":" + .destination.path' "$PROFILE")" == 'root@host.tailnet.example.:/srv/j12zcontent/repo' ]] || fail "beta drift"
[[ "$(jq -r '.ownership.owner + ":" + .ownership.group' "$PROFILE")" == contentdev:contentdev ]] || fail "beta ownership drift"
[[ "$(jq -r '.marker.name' "$PROFILE")" == .CONTENT_DEV_MUTAGEN_MIRROR ]] || fail "marker drift"
[[ "$(jq -r '.session.name' "$PROFILE")" == j12z-content-bluebell ]] || fail "session name drift"
[[ "$(jq -r '.session.state_directory' "$PROFILE")" == '~/.local/state/live-mirror/content-dev-sync' ]] || fail "shared state drift"
[[ "$(jq -r '.log_directory' "$PROFILE")" == '~/.local/log/content-dev-sync' ]] || fail "log isolation drift"
[[ "$(jq -r '.launch_agent.label' "$PROFILE")" == com.j12z.content-dev-sync ]] || fail "LaunchAgent label drift"
[[ "$(jq -r '.compatibility.strategy' "$PROFILE")" == replace ]] || fail "canary must use reversible replacement"
[[ "$(jq -r '.compatibility.legacy_state_directory' "$PROFILE")" == '~/.local/state/content-dev-sync' ]] || fail "rollback state drift"
[[ "$(jq -r '.compatibility.legacy_session_name' "$PROFILE")" == j12z-content-bluebell ]] || fail "legacy session drift"
[[ "$(jq -r '.compatibility.legacy_launch_agent_label' "$PROFILE")" == com.j12z.content-dev-sync ]] || fail "legacy LaunchAgent drift"

for ignore in .CONTENT_DEV_MUTAGEN_MIRROR /exports .kiwi/state '**/.kiwi/state'; do
  jq -e --arg ignore "$ignore" '.ignores | index($ignore) != null' "$PROFILE" >/dev/null || fail "profile ignore missing: $ignore"
done
merged_ignores="$("$SHARED/profile.py" ignores "$PROFILE" --repo-root "$ROOT" --common-ignores "$SHARED/common-ignores.txt")"
for ignore in .git .env node_modules secrets logs pb_data '*.sqlite' /exports; do
  grep -Fxq "$ignore" <<<"$merged_ignores" || fail "merged ignore missing: $ignore"
done

fake="$(mktemp -d)"
trap 'rm -rf "$fake"' EXIT
mkdir -p "$fake/home"
HOME="$fake/home" "$SHARED/apply.sh" "$PROFILE" dry-run >/dev/null
HOME="$fake/home" "$SHARED/launchd.sh" "$PROFILE" dry-run >/dev/null
[[ ! -e "$fake/home/.local/libexec/live-mirror" ]] || fail "dry-run installed Mutagen"
[[ ! -e "$fake/home/Library/LaunchAgents" ]] || fail "dry-run installed LaunchAgent"
plutil -lint "$SHARED/com.jeremiealcaraz.live-mirror.plist.template" >/dev/null

for recipe in apply start status monitor flush pause resume smoke check stop launchd-check test; do
  rg -q "^content-dev-sync-${recipe}" "$ROOT/justfile" || fail "missing just recipe: $recipe"
done
for recipe in apply start status monitor flush pause resume smoke check stop launchd-check; do
  block="$(awk -v name="content-dev-sync-${recipe}" '$0 ~ "^" name {capture=1} capture {print; if (capture && /^$/) exit}' "$ROOT/justfile")"
  grep -Fq 'ops/mutagen/live-mirror/' <<<"$block" || fail "recipe does not delegate to shared engine: $recipe"
done

if rg -n 'hosts/marigold/services/content-dev-sync/(apply|bootstrap|check|content-dev-sync|install-launchd)\.sh' "$ROOT/justfile" >/dev/null; then
  fail "justfile still calls a removed legacy controller"
fi
printf 'content-dev-sync tests: thin profile, shared recipes, exclusions, rollback identity, dry-runs and duplication removal passed\n'

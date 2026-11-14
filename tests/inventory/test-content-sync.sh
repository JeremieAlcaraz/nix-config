#!/usr/bin/env bash
# shellcheck disable=SC2088 # Profile values deliberately preserve a literal ~/ prefix.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVICE="$ROOT/hosts/marigold/services/content-sync"
PROFILE="$SERVICE/mimicontent-live-mirror.json"
PLACEHOLDER_PROFILE="$SERVICE/live-mirror.json"
LEGACY_PROFILE="$SERVICE/legacy-live-mirror.json"
SHARED="$ROOT/ops/mutagen/live-mirror"
MARKER="$ROOT/hosts/bluebell/services/content/.CONTENT_MUTAGEN_MIRROR"
fail() { echo "content-sync test failed: $*" >&2; exit 1; }

for file in "$PROFILE" "$PLACEHOLDER_PROFILE" "$LEGACY_PROFILE" "$SERVICE/migrate.sh" "$SERVICE/README.md" "$SERVICE/RECONCILIATION-800.md" "$MARKER" "$ROOT/hosts/bluebell/services/content/j12z-mutagen.md"; do
  [[ -f "$file" ]] || fail "missing contract file: $file"
done
for duplicate in \
  apply.sh bootstrap.sh check.sh content-sync.sh install-launchd.sh \
  com.j12z.content-sync.plist.template runtime-versions.env openssh/ssh openssh/scp; do
  [[ ! -e "$SERVICE/$duplicate" ]] || fail "legacy controller duplication remains: $duplicate"
done

[[ "$(jq -r '.spec.workloads[] | select(.name=="content-sync") | .runtime' "$ROOT/hosts/marigold/inventory.yaml")" == native-launchd ]] || fail "Marigold workload is not native-launchd"
grep -Fq 'RUNTIME MIRROR — DO NOT EDIT HERE' "$MARKER" || fail "mirror marker warning missing"
"$SHARED/profile.py" validate "$PROFILE" --repo-root "$ROOT" >/dev/null
"$SHARED/profile.py" validate "$PLACEHOLDER_PROFILE" --repo-root "$ROOT" >/dev/null
"$SHARED/profile.py" validate "$LEGACY_PROFILE" --repo-root "$ROOT" >/dev/null
bash -n "$SERVICE/migrate.sh"
[[ -x "$SERVICE/migrate.sh" ]] || fail "migration controller is not executable"

[[ "$(jq -r '.id' "$PROFILE")" == mimicontent-code-sync ]] || fail "canonical profile id drift"
[[ "$(jq -r '.source' "$PROFILE")" == '~/code/mimicontent' ]] || fail "canonical alpha drift"
[[ "$(jq -r '.destination.host + ":" + .destination.path' "$PROFILE")" == 'root@host.tailnet.example.:/srv/j12zcontent/repo' ]] || fail "beta drift"
[[ "$(jq -r '.ownership.owner + ":" + .ownership.group' "$PROFILE")" == contentdev:contentdev ]] || fail "beta ownership drift"
[[ "$(jq -r '.marker.name' "$PROFILE")" == .CONTENT_MUTAGEN_MIRROR ]] || fail "marker drift"
[[ "$(jq -r '.session.name' "$PROFILE")" == mimicontent-code-bluebell ]] || fail "canonical session name drift"
[[ "$(jq -r '.session.state_directory' "$PROFILE")" == '~/.local/state/live-mirror/mimicontent-code-sync' ]] || fail "canonical state drift"
[[ "$(jq -r '.log_directory' "$PROFILE")" == '~/.local/log/mimicontent-code-sync' ]] || fail "log isolation drift"
[[ "$(jq -r '.launch_agent.label' "$PROFILE")" == com.j12z.mimicontent-code-sync ]] || fail "LaunchAgent label drift"
[[ "$(jq -r '.compatibility.strategy' "$PROFILE")" == new ]] || fail "code-only session must use independent state"
[[ "$(jq -r '[.compatibility.legacy_controller, .compatibility.legacy_state_directory, .compatibility.legacy_session_name, .compatibility.legacy_launch_agent_label] | all(. == null)' "$PROFILE")" == true ]] || fail "new profile unexpectedly aliases legacy state"
[[ "$(jq -r '.source' "$PLACEHOLDER_PROFILE")" == '~/code/j12zcontent' ]] || fail "placeholder profile alpha drift"
[[ "$(jq -r '.session.name' "$PLACEHOLDER_PROFILE")" == j12z-content-code-bluebell ]] || fail "placeholder profile session drift"
[[ "$(jq -r '.session.name' "$LEGACY_PROFILE")" == j12z-content-bluebell ]] || fail "preserved profile session drift"
[[ "$(jq -r '.session.state_directory' "$LEGACY_PROFILE")" == '~/.local/state/live-mirror/content-sync' ]] || fail "preserved profile state drift"
[[ "$(jq -r '.launch_agent.label' "$LEGACY_PROFILE")" == com.j12z.content-dev-sync ]] || fail "preserved LaunchAgent drift"

for ignore in .CONTENT_MUTAGEN_MIRROR /content /exports '/apps/kiwifs/tmp' '/apps/kiwifs/ui/dist' '/apps/kiwifs/ui/node_modules' '!/apps/kiwifs/internal/storage'; do
  jq -e --arg ignore "$ignore" '.ignores | index($ignore) != null' "$PROFILE" >/dev/null || fail "profile ignore missing: $ignore"
done
merged_ignores="$("$SHARED/profile.py" ignores "$PROFILE" --repo-root "$ROOT" --common-ignores "$SHARED/common-ignores.txt")"
for ignore in .git .env node_modules secrets logs pb_data '*.sqlite' /content /exports '!/apps/kiwifs/internal/storage'; do
  grep -Fxq "$ignore" <<<"$merged_ignores" || fail "merged ignore missing: $ignore"
done

fake="$(mktemp -d)"
trap 'rm -rf "$fake"' EXIT
mkdir -p "$fake/home"
HOME="$fake/home" "$SHARED/apply.sh" "$PROFILE" dry-run >/dev/null
HOME="$fake/home" "$SHARED/launchd.sh" "$PROFILE" dry-run >/dev/null
HOME="$fake/home" "$SERVICE/migrate.sh" dry-run >/dev/null
for invocation in 'apply wrong-confirmation' 'apply content-code-only' 'rollback restore-legacy'; do
  # shellcheck disable=SC2086
  if HOME="$fake/home" "$SERVICE/migrate.sh" $invocation >/dev/null 2>&1; then
    fail "retired placeholder migration accepted: $invocation"
  fi
done
[[ ! -e "$fake/home/.local/libexec/live-mirror" ]] || fail "dry-run installed Mutagen"
[[ ! -e "$fake/home/Library/LaunchAgents" ]] || fail "dry-run installed LaunchAgent"
python3 -c 'import plistlib, sys; plistlib.load(open(sys.argv[1], "rb"))' "$SHARED/com.jeremiealcaraz.live-mirror.plist.template"

for recipe in apply start status monitor flush pause resume smoke check stop launchd-check test; do
  rg -q "^content-sync-${recipe}" "$ROOT/justfile" || fail "missing just recipe: $recipe"
done
for recipe in apply start status monitor flush pause resume smoke check stop launchd-check; do
  block="$(awk -v name="content-sync-${recipe}" '$0 ~ "^" name {capture=1} capture {print; if (capture && /^$/) exit}' "$ROOT/justfile")"
  grep -Fq 'ops/mutagen/live-mirror/' <<<"$block" || fail "recipe does not delegate to shared engine: $recipe"
  grep -Fq 'mimicontent-live-mirror.json' <<<"$block" || fail "recipe does not use canonical MimiContent profile: $recipe"
done

if rg -n 'hosts/marigold/services/content-sync/(apply|bootstrap|check|content-sync|install-launchd)\.sh' "$ROOT/justfile" >/dev/null; then
  fail "justfile still calls a removed legacy controller"
fi
rg -q '^content-sync-migrate' "$ROOT/justfile" || fail "missing guarded migration recipe"
printf 'content-sync tests: MimiContent profile, runtime exclusions, preserved history, retired placeholder migration and dry-runs passed\n'

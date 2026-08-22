#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
REMOTE="$ROOT/hosts/anemone/services/mimifit/pi-web"
fail() { echo "Pi Web update state-machine test failed: $*" >&2; exit 1; }

for script in apply-update-remote.sh rollback-update-remote.sh finalize-update-remote.sh stage-update-remote.sh; do
  bash -n "$REMOTE/$script"
done

sandbox="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$sandbox"' EXIT
fake="$sandbox/bin"; state="$sandbox/state"; mkdir -p "$fake" "$state"
cat >"$fake/systemctl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
command="$1"; shift
case "$command" in
  is-active) [[ -e "$FAKE_STATE/service-active" ]] ;;
  show)
    service="${@: -1}"
    case "$service" in
      mimifit-pocketbase.service) printf '%s\n' 101 ;;
      pi-telegram-channel.service) printf '%s\n' 102 ;;
      caddy.service) printf '%s\n' 103 ;;
      mimifit-pi-web.service) [[ -e "$FAKE_STATE/service-active" ]] && printf '%s\n' 104 || printf '%s\n' 0 ;;
      *) exit 1 ;;
    esac
    ;;
  stop) rm -f "$FAKE_STATE/service-active" ;;
  start)
    current="$(readlink -f "$MIMIFIT_PI_WEB_BASE/current")"
    if [[ -e "$FAKE_STATE/fail-start" ]] || [[ -e "$FAKE_STATE/fail-old-start" && "$current" == */old ]]; then exit 1; fi
    : >"$FAKE_STATE/service-active"
    ;;
  daemon-reload) ;;
  *) echo "unsupported fake systemctl command: $command" >&2; exit 2 ;;
esac
EOF
cat >"$fake/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
current="$(readlink -f "$MIMIFIT_PI_WEB_BASE/current")"
if [[ -e "$FAKE_STATE/fail-new-health" && "$current" == */new ]]; then exit 22; fi
if [[ -e "$FAKE_STATE/fail-old-health" && "$current" == */old ]]; then exit 22; fi
printf '{"status":"ok","runtime":"pi","canonicalWritesAllowed":false}\n'
EOF
cat >"$fake/systemd-analyze" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat >"$fake/install" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
args=()
while (($#)); do
  case "$1" in
    -o|-g) shift 2 ;;
    *) args+=("$1"); shift ;;
  esac
done
exec /usr/bin/install "${args[@]}"
EOF
cat >"$fake/mv" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
  -T|-Tf|-fT)
    source="$2"; destination="$3"
    rm -rf "$destination"
    exec /bin/mv "$source" "$destination"
    ;;
  *) exec /bin/mv "$@" ;;
esac
EOF
chmod +x "$fake"/*

setup() {
  rm -rf "$sandbox/root" "$state"; mkdir -p "$state"; : >"$state/service-active"
  base="$sandbox/root/opt/mimifit-pi-web"
  etc_dir="$sandbox/root/etc/mimifit-pi-web"
  unit_dir="$sandbox/root/etc/systemd/system"
  agent_dir="$sandbox/root/var/lib/mimifit-pi-web/agent"
  mkdir -p "$base/releases/old/product/apps/assistants/pi-web/dist/src" \
    "$base/releases/old/product/.pi/extensions/mimifit" \
    "$base/releases/new/product/apps/assistants/pi-web/dist/src" \
    "$base/releases/new/product/.pi/extensions/mimifit" \
    "$base/.staged-updates/new" "$etc_dir" "$unit_dir" "$agent_dir"
  : >"$base/releases/old/product/apps/assistants/pi-web/dist/src/server.js"
  : >"$base/releases/old/product/.pi/extensions/mimifit/index.ts"
  : >"$base/releases/new/product/apps/assistants/pi-web/dist/src/server.js"
  : >"$base/releases/new/product/.pi/extensions/mimifit/index.ts"
  ln -s "$base/releases/old" "$base/current"
  ln -s "$base/.staged-updates/new" "$base/.staged-update"
  printf '%s\n' "$base/releases/new" >"$base/.staged-updates/new/release"
  for file in runtime.env mimifit-pi-web.service models.json settings.json; do printf 'new-%s\n' "$file" >"$base/.staged-updates/new/$file"; done
  printf 'old-runtime\n' >"$etc_dir/runtime.env"
  printf 'old-unit\n' >"$unit_dir/mimifit-pi-web.service"
  printf 'old-models\n' >"$agent_dir/models.json"
  printf 'old-settings\n' >"$agent_dir/settings.json"
  export PATH="$fake:$ORIGINAL_PATH" FAKE_STATE="$state"
  export MIMIFIT_PI_WEB_BASE="$base" MIMIFIT_PI_WEB_ETC_DIR="$etc_dir" MIMIFIT_PI_WEB_UNIT_DIR="$unit_dir"
  export MIMIFIT_PI_WEB_AGENT_DIR="$agent_dir" MIMIFIT_PI_WEB_HEALTH_ATTEMPTS=1 MIMIFIT_PI_WEB_HEALTH_DELAY=0
}
ORIGINAL_PATH="$PATH"

setup
EXPECTED_RID=new "$REMOTE/apply-update-remote.sh" >/dev/null
[[ "$(readlink -f "$base/current")" == "$base/releases/new" ]] || fail "apply did not switch release"
[[ -d "$base/.update-rollback" ]] || fail "apply did not arm rollback"
"$REMOTE/finalize-update-remote.sh"
[[ ! -e "$base/.update-rollback" && ! -e "$base/.staged-update" ]] || fail "finalize left update state"

setup
mkdir "$base/.update-rollback"
if EXPECTED_RID=new "$REMOTE/apply-update-remote.sh" >/dev/null 2>&1; then fail "apply overwrote armed rollback"; fi
[[ -d "$base/.update-rollback" ]] || fail "armed rollback was deleted"

setup
: >"$state/fail-new-health"
if EXPECTED_RID=new "$REMOTE/apply-update-remote.sh" >/dev/null 2>&1; then fail "apply ignored local health failure"; fi
rm -f "$state/fail-new-health"
[[ -d "$base/.update-rollback" ]] || fail "failed apply lost rollback evidence"
"$REMOTE/rollback-update-remote.sh" >/dev/null
[[ "$(readlink -f "$base/current")" == "$base/releases/old" ]] || fail "rollback did not restore release"
[[ ! -e "$base/.update-rollback" ]] || fail "successful rollback retained stale evidence"

setup
: >"$state/fail-new-health"
EXPECTED_RID=new "$REMOTE/apply-update-remote.sh" >/dev/null 2>&1 || true
rm -f "$state/fail-new-health"
: >"$state/fail-old-start"
if "$REMOTE/rollback-update-remote.sh" >/dev/null 2>&1; then fail "rollback masked restored-service start failure"; fi
[[ -d "$base/.update-rollback" ]] || fail "failed rollback deleted recovery evidence"

setup
mkdir "$base/.update-rollback"
archive="$sandbox/dummy.tar.gz"; : >"$archive"
if RID=new SOURCE_REF=source NODE_VERSION=1 NODE_SHA=sha REMOTE_ARCHIVE="$archive" CLOVER_URL=https://example.test CLOVER_MODEL=model \
  "$REMOTE/stage-update-remote.sh" >/dev/null 2>&1; then fail "stage ran while rollback was armed"; fi

setup
set +e
EXPECTED_RID=new "$REMOTE/apply-update-remote.sh" >/dev/null 2>&1 & first=$!
EXPECTED_RID=new "$REMOTE/apply-update-remote.sh" >/dev/null 2>&1 & second=$!
wait "$first"; first_status=$?
wait "$second"; second_status=$?
set -e
successes=0
[[ "$first_status" == 0 ]] && successes=$((successes + 1))
[[ "$second_status" == 0 ]] && successes=$((successes + 1))
[[ "$successes" == 1 ]] || fail "concurrent applies were not exclusive"
[[ -d "$base/.update-rollback" ]] || fail "concurrent apply lost rollback evidence"

printf 'Pi Web update state-machine tests: concurrent apply exclusion, local failure recovery, rollback failure retention and stage refusal passed\n'

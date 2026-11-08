#!/usr/bin/env bash
set -euo pipefail
export COPYFILE_DISABLE=1

MODE="${1:-dry-run}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SERVICE_DIR="$ROOT/hosts/anemone/services/mimifit/pi-web"
source "$SERVICE_DIR/release.conf"
HOST="${MIMIFIT_PI_WEB_HOST:-anemone}"
SOURCE_DIR="${MIMIFIT_PI_WEB_SOURCE:-$HOME/c/mimifit}"
RID="${MIMIFIT_PI_WEB_SOURCE_REF:0:12}-node${MIMIFIT_PI_WEB_NODE_VERSION}"
SERVICE="mimifit-pi-web.service"
REMOTE_ARCHIVE="/tmp/mimifit-pi-web-$RID.tar.gz"
BUILD_ONLY="${MIMIFIT_PI_WEB_BUILD_ONLY:-0}"
COREPACK_BIN="${MIMIFIT_PI_WEB_COREPACK_BIN:-/opt/homebrew/bin/corepack}"
NODE_BIN="${MIMIFIT_PI_WEB_BUILD_NODE_BIN:-/opt/homebrew/bin/node}"
STAGE_REMOTE="$SERVICE_DIR/stage-update-remote.sh"
APPLY_REMOTE="$SERVICE_DIR/apply-update-remote.sh"
ROLLBACK_REMOTE="$SERVICE_DIR/rollback-update-remote.sh"
FINALIZE_REMOTE="$SERVICE_DIR/finalize-update-remote.sh"
REMOTE_LOCK="/run/lock/mimifit-pi-web-deploy.lock"

log() { printf '[mimifit-pi-web] %s\n' "$*"; }
need() { command -v "$1" >/dev/null 2>&1 || { echo "missing required command: $1" >&2; exit 127; }; }

CONFIRMATION="${2:-}"
CONFIRM="MIMIFIT-PI-WEB-PRODUCTION-UPDATE"
PUBLIC_URL="${MIMIFIT_ASSISTANT_TAILSCALE_URL:-https://host.tailnet.example}"

case "$MODE" in
  dry-run)
    cat <<EOF_PLAN
DRY RUN: prepare or apply a steady-state MimiFit Pi Web production update
  host:              $HOST
  source commit:     $MIMIFIT_PI_WEB_SOURCE_REF
  runtime/model:     pi / $MIMIFIT_PI_WEB_MODEL
  release:           /opt/mimifit-pi-web/releases/$RID
  service:           $SERVICE
  bind:              127.0.0.1:$MIMIFIT_PI_WEB_PORT only
  state:             /var/lib/mimifit-pi-web/agent (preserved in place)
  PocketBase:        $MIMIFIT_PI_WEB_POCKETBASE_URL (PID must remain unchanged)
  Telegram boundary: pi-telegram-channel.service PID and state must remain unchanged
  publication:       existing svc:mimifit-assistant route remains unchanged
  build only:        $BUILD_ONLY

Stage builds and installs an immutable candidate while the current service stays
healthy. A shared host lock serializes stage/apply/rollback, and armed recovery
evidence blocks new mutations. Apply or explicit rollback requires $CONFIRM; apply
switches atomically, validates local/public health, and restores on failure.
No SSH, build, service, secret, Tailscale or data mutation was performed.
EOF_PLAN
    exit 0
    ;;
  stage) ;;
  apply|rollback)
    [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "confirmation must be $CONFIRM" >&2; exit 2; }
    ;;
  *) echo "Usage: $0 [dry-run|stage|apply|rollback] [confirmation]" >&2; exit 2 ;;
esac

for command in curl jq tailscale; do need "$command"; done

rollback_remote() {
  tailscale ssh "root@$HOST" "flock -n $(printf '%q' "$REMOTE_LOCK") bash -s" <"$ROLLBACK_REMOTE"
}

rollback_is_armed() {
  tailscale ssh "root@$HOST" 'test -d /opt/mimifit-pi-web/.update-rollback'
}

if [[ "$MODE" == rollback ]]; then
  rollback_remote
  curl -fsS --max-time 20 "$PUBLIC_URL/health" | jq -e '.status == "ok" and .runtime == "pi" and .canonicalWritesAllowed == false' >/dev/null
  log "Previous Pi Web release restored and public health validated"
  exit 0
fi

if [[ "$MODE" == apply ]]; then
  recover() {
    status=$?
    trap - ERR
    if rollback_is_armed; then
      echo "Pi Web update failed; restoring the previous release" >&2
      if rollback_remote; then
        if ! curl -fsS --max-time 20 "$PUBLIC_URL/health" | jq -e '.status == "ok" and .runtime == "pi" and .canonicalWritesAllowed == false' >/dev/null; then
          echo "CRITICAL: restored Pi Web release failed public health validation" >&2
        fi
      else
        echo "CRITICAL: Pi Web rollback failed; recovery evidence remains armed on $HOST" >&2
      fi
    else
      echo "Pi Web update failed before rollback was armed; current release was not switched" >&2
    fi
    exit "$status"
  }
  trap recover ERR
  tailscale ssh "root@$HOST" \
    "EXPECTED_RID=$(printf '%q' "$RID") flock -n $(printf '%q' "$REMOTE_LOCK") bash -s" \
    <"$APPLY_REMOTE"
  curl -fsS --max-time 20 "$PUBLIC_URL/health" | jq -e '.status == "ok" and .runtime == "pi" and .canonicalWritesAllowed == false' >/dev/null
  tailscale ssh "root@$HOST" "flock -n $(printf '%q' "$REMOTE_LOCK") bash -s" <"$FINALIZE_REMOTE"
  trap - ERR
  log "Pi Web production update applied and public health validated"
  exit 0
fi

for command in git grep sha256sum tar; do need "$command"; done
[[ -x "$NODE_BIN" && -x "$COREPACK_BIN" ]] || { echo "Node.js/Corepack build tools are missing" >&2; exit 127; }
[[ -d "$SOURCE_DIR/.git" ]] || { echo "missing MimiFit source checkout: $SOURCE_DIR" >&2; exit 1; }
git -C "$SOURCE_DIR" cat-file -e "${MIMIFIT_PI_WEB_SOURCE_REF}^{commit}" 2>/dev/null || { echo "pinned MimiFit commit is unavailable" >&2; exit 1; }

work_dir="$(mktemp -d)"
cleanup() { rm -rf "$work_dir"; }
trap cleanup EXIT
mkdir -p "$work_dir/source" "$work_dir/bundle/release/product/apps/assistants"

git -C "$SOURCE_DIR" archive "$MIMIFIT_PI_WEB_SOURCE_REF" \
  .npmrc package.json pnpm-lock.yaml pnpm-workspace.yaml .pi \
  apps/assistants/core apps/assistants/pi-web \
  | tar -xf - -C "$work_dir/source"

[[ "$(jq -r .packageManager "$work_dir/source/package.json")" == "pnpm@$MIMIFIT_PI_WEB_PNPM_VERSION" ]] || { echo "pnpm pin mismatch" >&2; exit 1; }
[[ "$(cd "$work_dir/source" && "$COREPACK_BIN" pnpm --version)" == "$MIMIFIT_PI_WEB_PNPM_VERSION" ]] || { echo "Corepack pnpm resolution mismatch" >&2; exit 1; }

log "building locked Web host, shared core and Pi resource deployments"
(
  cd "$work_dir/source"
  "$COREPACK_BIN" pnpm install --frozen-lockfile
  "$COREPACK_BIN" pnpm --filter @mimifit/assistant-core build
  "$COREPACK_BIN" pnpm --filter @mimifit/pi-web build
  "$COREPACK_BIN" pnpm --filter @mimifit/pi-web --prod deploy --legacy "$work_dir/bundle/release/product/apps/assistants/pi-web"
  "$COREPACK_BIN" pnpm --filter @mimifit/pi-runtime --prod deploy --legacy "$work_dir/bundle/release/product/.pi"
)
rm -rf "$work_dir/bundle/release/product/apps/assistants/pi-web/test" "$work_dir/bundle/release/product/.pi/test"
# pnpm can also retain the workspace package's test fixtures via its self-link.
rm -rf "$work_dir/bundle/release/product/.pi/node_modules/.pnpm/node_modules/@mimifit/pi-runtime/test"
rm -f "$work_dir/bundle/release/product/apps/assistants/pi-web/README.md"
find "$work_dir/bundle/release/product" \( -name '.env' -o -name '.env.*' -o -name '*.env.example' \) -delete

node_archive="$work_dir/$MIMIFIT_PI_WEB_NODE_ARCHIVE"
curl --fail --location --retry 3 --silent --show-error \
  "https://nodejs.org/dist/v$MIMIFIT_PI_WEB_NODE_VERSION/$MIMIFIT_PI_WEB_NODE_ARCHIVE" \
  --output "$node_archive"
[[ "$(sha256sum "$node_archive" | awk '{print $1}')" == "$MIMIFIT_PI_WEB_NODE_SHA256" ]] || { echo "Node.js archive checksum mismatch" >&2; exit 1; }
tar -xJf "$node_archive" -C "$work_dir"
mv "$work_dir/node-v$MIMIFIT_PI_WEB_NODE_VERSION-linux-x64" "$work_dir/bundle/release/node"
printf '%s\n' "$MIMIFIT_PI_WEB_SOURCE_REF" >"$work_dir/bundle/release/SOURCE_REF"
printf '%s\n' "$MIMIFIT_PI_WEB_NODE_VERSION" >"$work_dir/bundle/release/NODE_VERSION"
printf '%s\n' "$MIMIFIT_PI_WEB_NODE_SHA256" >"$work_dir/bundle/release/NODE_ARCHIVE_SHA256"
printf '%s\n' "$RID" >"$work_dir/bundle/release/RELEASE_ID"
install -m 0755 "$SERVICE_DIR/preflight.sh" "$work_dir/bundle/release/preflight.sh"
install -m 0644 "$SERVICE_DIR/runtime.env" "$work_dir/bundle/runtime.env"
install -m 0644 "$SERVICE_DIR/$SERVICE" "$work_dir/bundle/$SERVICE"
find "$work_dir/bundle" -name '._*' -delete

server="$work_dir/bundle/release/product/apps/assistants/pi-web/dist/src/server.js"
[[ -f "$server" ]]
[[ -f "$work_dir/bundle/release/product/apps/assistants/pi-web/src/auth/pocketbase-auth.ts" ]]
[[ -f "$work_dir/bundle/release/product/.pi/extensions/mimifit/index.ts" ]]
[[ -f "$work_dir/bundle/release/product/.pi/skills/mimifit-assistant/SKILL.md" ]]
[[ -d "$work_dir/bundle/release/product/.pi/node_modules/@mimifit/assistant-core" ]]
if find "$work_dir/bundle" \( -name '.env' -o -name '.env.*' \) -print -quit | grep -q .; then
  echo "refusing canary bundle containing environment files" >&2
  exit 1
fi
if grep -R -I -E -n '(OPENAI_API_KEY|MIMIFIT_POCKETBASE_PASSWORD)=[^[:space:]"'\'']{8,}|sk-[A-Za-z0-9_-]{20,}|cpa_[A-Za-z0-9_-]{8,}' "$work_dir/bundle" >/dev/null; then
  echo "refusing canary bundle containing credential-like material" >&2
  exit 1
fi

mkdir -p "$work_dir/local-agent/web-cwd"
log "validating provider-free local Pi health boundary"
(
  cd "$work_dir/bundle/release/product"
  MIMIFIT_ASSISTANT_RUNTIME=pi \
  MIMIFIT_ASSISTANT_PORT=18093 \
  MIMIFIT_PI_AGENT_DIR="$work_dir/local-agent" \
  "$NODE_BIN" "$server" >"$work_dir/local-server.log" 2>&1 &
  echo $! >"$work_dir/local.pid"
)
local_pid="$(cat "$work_dir/local.pid")"
local_cleanup() { kill "$local_pid" >/dev/null 2>&1 || true; wait "$local_pid" >/dev/null 2>&1 || true; }
trap 'local_cleanup; cleanup' EXIT
healthy=0
for _ in $(seq 1 60); do
  if curl -fsS --max-time 1 http://127.0.0.1:18093/health 2>/dev/null | jq -e '.runtime == "pi" and .canonicalWritesAllowed == false' >/dev/null 2>&1; then healthy=1; break; fi
  sleep 0.1
done
local_cleanup
trap cleanup EXIT
[[ "$healthy" == 1 ]] || { cat "$work_dir/local-server.log" >&2; echo "local Pi Web health failed" >&2; exit 1; }
if [[ "$BUILD_ONLY" == 1 ]]; then
  log "build-only validation passed; no remote mutation performed"
  exit 0
fi
[[ "$BUILD_ONLY" == 0 ]] || { echo "MIMIFIT_PI_WEB_BUILD_ONLY must be 0 or 1" >&2; exit 2; }

log "uploading immutable candidate"
tar --no-xattrs -C "$work_dir/bundle" -czf - . | tailscale ssh "root@$HOST" "umask 077; cat > '$REMOTE_ARCHIVE'"

log "staging immutable candidate while the current production service remains active"
tailscale ssh "root@$HOST" \
  "RID=$(printf '%q' "$RID") SOURCE_REF=$(printf '%q' "$MIMIFIT_PI_WEB_SOURCE_REF") NODE_VERSION=$(printf '%q' "$MIMIFIT_PI_WEB_NODE_VERSION") NODE_SHA=$(printf '%q' "$MIMIFIT_PI_WEB_NODE_SHA256") REMOTE_ARCHIVE=$(printf '%q' "$REMOTE_ARCHIVE") SERVICE=$(printf '%q' "$SERVICE") CLOVER_URL=$(printf '%q' "$MIMIFIT_PI_WEB_CLOVER_URL") CLOVER_MODEL=$(printf '%q' "${MIMIFIT_PI_WEB_MODEL#clover/}") flock -n $(printf '%q' "$REMOTE_LOCK") bash -s" \
  <"$STAGE_REMOTE"
log "Pi Web release $RID staged; current production service and boundary PIDs are unchanged"

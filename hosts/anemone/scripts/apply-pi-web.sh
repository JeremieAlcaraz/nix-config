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
healthy. Apply requires $CONFIRM, atomically switches the current release, validates
local and public health, and restores the previous release/configuration on failure.
No SSH, build, service, secret, Tailscale or data mutation was performed.
EOF_PLAN
    exit 0
    ;;
  stage) ;;
  apply)
    [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "confirmation must be $CONFIRM" >&2; exit 2; }
    ;;
  *) echo "Usage: $0 [dry-run|stage|apply] [confirmation]" >&2; exit 2 ;;
esac

for command in curl jq tailscale; do need "$command"; done

rollback_remote() {
  tailscale ssh "root@$HOST" 'set -euo pipefail
service=mimifit-pi-web.service
base=/opt/mimifit-pi-web
rollback="$base/.update-rollback"
test -s "$rollback/current-release"
old="$(cat "$rollback/current-release")"
[[ "$old" == "$base/releases/"* && -d "$old" ]]
systemctl stop "$service" || true
ln -sfn "$old" "$base/current.rollback"
mv -Tf "$base/current.rollback" "$base/current"
install -m 0640 -o root -g mimifit-pi-web "$rollback/runtime.env" /etc/mimifit-pi-web/runtime.env
install -m 0644 "$rollback/$service" "/etc/systemd/system/$service"
install -m 0600 -o mimifit-pi-web -g mimifit-pi-web "$rollback/models.json" /var/lib/mimifit-pi-web/agent/models.json
install -m 0600 -o mimifit-pi-web -g mimifit-pi-web "$rollback/settings.json" /var/lib/mimifit-pi-web/agent/settings.json
systemctl daemon-reload
systemctl start "$service"
healthy=0
for _ in $(seq 1 80); do
  if curl -fsS --max-time 2 http://127.0.0.1:8093/health | jq -e '\''.runtime == "pi" and .canonicalWritesAllowed == false'\'' >/dev/null 2>&1; then healthy=1; break; fi
  sleep .25
done
[[ "$healthy" == 1 ]]
rm -rf "$rollback"
'
}

if [[ "$MODE" == apply ]]; then
  switched=0
  recover() {
    status=$?
    if [[ "$switched" == 1 ]]; then
      echo "Pi Web update failed; restoring the previous release" >&2
      rollback_remote || true
    fi
    exit "$status"
  }
  trap recover ERR
  tailscale ssh "root@$HOST" "EXPECTED_RID=$(printf '%q' "$RID") bash -s" <<'REMOTE'
set -euo pipefail
service=mimifit-pi-web.service
base=/opt/mimifit-pi-web
staged="$base/.staged-update"
rollback="$base/.update-rollback"
test -s "$staged/release"
target="$(cat "$staged/release")"
[[ "$target" == "$base/releases/$EXPECTED_RID" && -d "$target" ]]
[[ -f "$target/product/apps/assistants/pi-web/dist/src/server.js" ]]
[[ -f "$target/product/.pi/extensions/mimifit/index.ts" ]]
current="$(readlink -f "$base/current")"
[[ "$current" == "$base/releases/"* && -d "$current" ]]
systemctl is-active --quiet "$service"
pb_pid="$(systemctl show -p MainPID --value mimifit-pocketbase.service)"
telegram_pid="$(systemctl show -p MainPID --value pi-telegram-channel.service)"
web_pid="$(systemctl show -p MainPID --value caddy.service)"
[[ "$pb_pid" =~ ^[1-9][0-9]*$ && "$telegram_pid" =~ ^[1-9][0-9]*$ && "$web_pid" =~ ^[1-9][0-9]*$ ]]
rm -rf "$rollback"
install -d -o root -g root -m 0700 "$rollback"
printf "%s\n" "$current" >"$rollback/current-release"
install -m 0600 /etc/mimifit-pi-web/runtime.env "$rollback/runtime.env"
install -m 0600 "/etc/systemd/system/$service" "$rollback/$service"
install -m 0600 /var/lib/mimifit-pi-web/agent/models.json "$rollback/models.json"
install -m 0600 /var/lib/mimifit-pi-web/agent/settings.json "$rollback/settings.json"
rollback_now() {
  status=$?
  trap - ERR
  systemctl stop "$service" >/dev/null 2>&1 || true
  ln -sfn "$current" "$base/current.rollback"
  mv -Tf "$base/current.rollback" "$base/current"
  install -m 0640 -o root -g mimifit-pi-web "$rollback/runtime.env" /etc/mimifit-pi-web/runtime.env
  install -m 0644 "$rollback/$service" "/etc/systemd/system/$service"
  install -m 0600 -o mimifit-pi-web -g mimifit-pi-web "$rollback/models.json" /var/lib/mimifit-pi-web/agent/models.json
  install -m 0600 -o mimifit-pi-web -g mimifit-pi-web "$rollback/settings.json" /var/lib/mimifit-pi-web/agent/settings.json
  systemctl daemon-reload
  systemctl start "$service" || true
  exit "$status"
}
trap rollback_now ERR
systemctl stop "$service"
ln -sfn "$target" "$base/current.new"
mv -Tf "$base/current.new" "$base/current"
install -m 0640 -o root -g mimifit-pi-web "$staged/runtime.env" /etc/mimifit-pi-web/runtime.env
install -m 0644 "$staged/$service" "/etc/systemd/system/$service"
install -m 0600 -o mimifit-pi-web -g mimifit-pi-web "$staged/models.json" /var/lib/mimifit-pi-web/agent/models.json
install -m 0600 -o mimifit-pi-web -g mimifit-pi-web "$staged/settings.json" /var/lib/mimifit-pi-web/agent/settings.json
systemctl daemon-reload
systemd-analyze verify "/etc/systemd/system/$service"
systemctl start "$service"
healthy=0
for _ in $(seq 1 80); do
  if curl -fsS --max-time 2 http://127.0.0.1:8093/health | jq -e '.runtime == "pi" and .canonicalWritesAllowed == false' >/dev/null 2>&1; then healthy=1; break; fi
  sleep .25
done
[[ "$healthy" == 1 ]]
[[ "$(systemctl show -p MainPID --value mimifit-pocketbase.service)" == "$pb_pid" ]]
[[ "$(systemctl show -p MainPID --value pi-telegram-channel.service)" == "$telegram_pid" ]]
[[ "$(systemctl show -p MainPID --value caddy.service)" == "$web_pid" ]]
trap - ERR
REMOTE
  switched=1
  curl -fsS --max-time 20 "$PUBLIC_URL/health" | jq -e '.status == "ok" and .runtime == "pi" and .canonicalWritesAllowed == false' >/dev/null
  tailscale ssh "root@$HOST" 'set -euo pipefail
service=mimifit-pi-web.service
base=/opt/mimifit-pi-web
systemctl is-active --quiet "$service"
curl -fsS http://127.0.0.1:8093/health | jq -e '\''.runtime == "pi" and .canonicalWritesAllowed == false'\'' >/dev/null
rm -rf "$base/.update-rollback" "$base/.staged-update"
'
  switched=0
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
  "RID=$(printf '%q' "$RID") SOURCE_REF=$(printf '%q' "$MIMIFIT_PI_WEB_SOURCE_REF") NODE_VERSION=$(printf '%q' "$MIMIFIT_PI_WEB_NODE_VERSION") NODE_SHA=$(printf '%q' "$MIMIFIT_PI_WEB_NODE_SHA256") REMOTE_ARCHIVE=$(printf '%q' "$REMOTE_ARCHIVE") SERVICE=$(printf '%q' "$SERVICE") CLOVER_URL=$(printf '%q' "$MIMIFIT_PI_WEB_CLOVER_URL") CLOVER_MODEL=$(printf '%q' "${MIMIFIT_PI_WEB_MODEL#clover/}") bash -s" <<'REMOTE'
set -euo pipefail
systemctl is-active --quiet "$SERVICE"
pb_pid="$(systemctl show -p MainPID --value mimifit-pocketbase.service)"
pi_pid="$(systemctl show -p MainPID --value "$SERVICE")"
telegram_pid="$(systemctl show -p MainPID --value pi-telegram-channel.service)"
web_pid="$(systemctl show -p MainPID --value caddy.service)"
[[ "$pb_pid" =~ ^[1-9][0-9]*$ && "$pi_pid" =~ ^[1-9][0-9]*$ && "$telegram_pid" =~ ^[1-9][0-9]*$ && "$web_pid" =~ ^[1-9][0-9]*$ ]]
[[ -s /etc/pi-telegram-channel/clover-api-key ]]

base=/opt/mimifit-pi-web
release_root="$base/releases"
target="$release_root/$RID"
staged="$base/.staged-update"
current="$(readlink -f "$base/current")"
[[ "$current" == "$release_root/"* && -d "$current" ]]
install -d -o root -g root -m 0755 "$base" "$release_root"
unpack="$(mktemp -d "$base/.stage.XXXXXX")"
trap 'rm -rf "$unpack"; rm -f "$REMOTE_ARCHIVE"' EXIT
tar -xzf "$REMOTE_ARCHIVE" -C "$unpack"
candidate="$unpack/release"
[[ -x "$candidate/node/bin/node" ]]
[[ "$("$candidate/node/bin/node" --version)" == "v$NODE_VERSION" ]]
grep -qx "$SOURCE_REF" "$candidate/SOURCE_REF"
grep -qx "$NODE_SHA" "$candidate/NODE_ARCHIVE_SHA256"
grep -qx "$RID" "$candidate/RELEASE_ID"
[[ -f "$candidate/product/apps/assistants/pi-web/dist/src/server.js" ]]
[[ -f "$candidate/product/.pi/extensions/mimifit/index.ts" ]]
[[ ! -e "$candidate/product/.pi/extensions/mimifit-assistant" ]]
if [[ ! -d "$target" ]]; then
  chown -R root:root "$candidate"
  find "$candidate" -type d -exec chmod 0755 {} +
  find "$candidate" -type f -exec chmod 0644 {} +
  chmod 0755 "$candidate/preflight.sh"
  find "$candidate/node/bin" -type f -exec chmod 0755 {} +
  mv "$candidate" "$target"
else
  grep -qx "$SOURCE_REF" "$target/SOURCE_REF"
fi

rm -rf "$staged"
install -d -o root -g root -m 0700 "$staged"
printf '%s\n' "$target" >"$staged/release"
install -m 0600 "$unpack/runtime.env" "$staged/runtime.env"
install -m 0600 "$unpack/$SERVICE" "$staged/$SERVICE"
CLOVER_URL="$CLOVER_URL" CLOVER_MODEL="$CLOVER_MODEL" STAGED="$staged" python3 - <<'PY'
import json, os
from pathlib import Path
staged = Path(os.environ['STAGED'])
model = os.environ['CLOVER_MODEL']
models = {'providers': {'clover': {
  'baseUrl': os.environ['CLOVER_URL'],
  'api': 'openai-responses',
  'apiKey': '!cat /run/credentials/mimifit-pi-web.service/clover-api-key',
  'models': [{'id': model, 'name': model + ' via Clover', 'reasoning': True,
              'input': ['text'], 'contextWindow': 272000, 'maxTokens': 128000}],
}}}
settings = {'enabledModels': ['clover/' + model], 'defaultProvider': 'clover', 'defaultModel': model}
(staged / 'models.json').write_text(json.dumps(models, indent=2) + '\n')
(staged / 'settings.json').write_text(json.dumps(settings, indent=2) + '\n')
PY
chmod 0600 "$staged/models.json" "$staged/settings.json"
[[ -d /var/lib/mimifit-pi-web/agent ]]
[[ -f /var/lib/mimifit-pi-web/agent/models.json ]]
[[ -f /var/lib/mimifit-pi-web/agent/settings.json ]]
[[ "$(systemctl show -p MainPID --value mimifit-pocketbase.service)" == "$pb_pid" ]]
[[ "$(systemctl show -p MainPID --value "$SERVICE")" == "$pi_pid" ]]
[[ "$(systemctl show -p MainPID --value pi-telegram-channel.service)" == "$telegram_pid" ]]
[[ "$(systemctl show -p MainPID --value caddy.service)" == "$web_pid" ]]
curl -fsS http://127.0.0.1:8090/api/health >/dev/null
curl -fsS http://127.0.0.1:8093/health | jq -e '.runtime == "pi" and .canonicalWritesAllowed == false' >/dev/null
rm -rf "$unpack"
rm -f "$REMOTE_ARCHIVE"
trap - EXIT
REMOTE
log "Pi Web release $RID staged; current production service and boundary PIDs are unchanged"

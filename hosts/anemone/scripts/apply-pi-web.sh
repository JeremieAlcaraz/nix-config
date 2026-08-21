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

case "$MODE" in
  dry-run)
    cat <<EOF_PLAN
DRY RUN: stage the final isolated MimiFit Pi Web runtime on Anemone
  host:              $HOST
  source commit:     $MIMIFIT_PI_WEB_SOURCE_REF
  runtime/model:     pi / $MIMIFIT_PI_WEB_MODEL
  release:           /opt/mimifit-pi-web/releases/$RID
  service:           $SERVICE (left disabled and stopped until finalization)
  bind:              127.0.0.1:$MIMIFIT_PI_WEB_PORT only
  state:             /var/lib/mimifit-pi-web (copied from the promoted canary)
  PocketBase:        $MIMIFIT_PI_WEB_POCKETBASE_URL (not restarted or migrated)
  Telegram boundary: pi-telegram-channel.service and its state are not changed
  publication:       existing svc:mimifit-assistant route remains unchanged
  build only:        $BUILD_ONLY

Stage builds an exact immutable MimiFit product and Pi resource bundle, installs
only the disabled final unit/profile, copies existing Web Pi session state, and
verifies unchanged production PIDs. Replacing the promoted canary process requires
a separate exact finalization confirmation. No SSH, build, service, secret, Tailscale or data mutation
was performed.
EOF_PLAN
    exit 0
    ;;
  stage) ;;
  *) echo "Usage: $0 [dry-run|stage]" >&2; exit 2 ;;
esac

for command in curl git grep jq sha256sum tar tailscale; do need "$command"; done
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

log "staging the disabled final service while proving production PID stability"
tailscale ssh "root@$HOST" \
  "RID=$(printf '%q' "$RID") SOURCE_REF=$(printf '%q' "$MIMIFIT_PI_WEB_SOURCE_REF") NODE_VERSION=$(printf '%q' "$MIMIFIT_PI_WEB_NODE_VERSION") NODE_SHA=$(printf '%q' "$MIMIFIT_PI_WEB_NODE_SHA256") REMOTE_ARCHIVE=$(printf '%q' "$REMOTE_ARCHIVE") SERVICE=$(printf '%q' "$SERVICE") CLOVER_URL=$(printf '%q' "$MIMIFIT_PI_WEB_CLOVER_URL") CLOVER_MODEL=$(printf '%q' "${MIMIFIT_PI_WEB_MODEL#clover/}") bash -s" <<'REMOTE'
set -euo pipefail
systemctl is-active --quiet "$SERVICE" && { echo "refusing to stage over the active final Pi Web service" >&2; exit 1; }
pb_pid="$(systemctl show -p MainPID --value mimifit-pocketbase.service)"
current_pi_pid="$(systemctl show -p MainPID --value mimifit-pi-web-canary.service)"
telegram_state="$(systemctl is-active pi-telegram-channel.service || true)"
[[ "$pb_pid" =~ ^[1-9][0-9]*$ && "$current_pi_pid" =~ ^[1-9][0-9]*$ ]]
[[ -s /etc/pi-telegram-channel/clover-api-key ]]

base=/opt/mimifit-pi-web
release_root="$base/releases"
target="$release_root/$RID"
current="$base/current"
if ! id mimifit-pi-web >/dev/null 2>&1; then
  useradd --system --user-group --home-dir /nonexistent --shell /usr/sbin/nologin mimifit-pi-web
fi
install -d -o root -g root -m 0755 "$base" "$release_root"
unpack="$(mktemp -d "$base/.stage.XXXXXX")"
trap 'rm -rf "$unpack"; rm -f "$REMOTE_ARCHIVE"' EXIT
tar -xzf "$REMOTE_ARCHIVE" -C "$unpack"
candidate="$unpack/release"
[[ -x "$candidate/node/bin/node" ]]
[[ "$($candidate/node/bin/node --version)" == "v$NODE_VERSION" ]]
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

install -d -o root -g mimifit-pi-web -m 0750 /etc/mimifit-pi-web
install -m 0640 -o root -g mimifit-pi-web "$unpack/runtime.env" /etc/mimifit-pi-web/runtime.env
install -m 0644 "$unpack/$SERVICE" "/etc/systemd/system/$SERVICE"
install -d -o mimifit-pi-web -g mimifit-pi-web -m 0700 \
  /var/lib/mimifit-pi-web /var/lib/mimifit-pi-web/agent
if [[ -d /var/lib/mimifit-pi-web-canary/agent ]]; then
  cp -a /var/lib/mimifit-pi-web-canary/agent/. /var/lib/mimifit-pi-web/agent/
fi
install -d -o mimifit-pi-web -g mimifit-pi-web -m 0700 /var/lib/mimifit-pi-web/agent/web-cwd
CLOVER_URL="$CLOVER_URL" CLOVER_MODEL="$CLOVER_MODEL" python3 - <<'PY'
import json, os
from pathlib import Path
agent = Path('/var/lib/mimifit-pi-web/agent')
model = os.environ['CLOVER_MODEL']
models = {'providers': {'clover': {
  'baseUrl': os.environ['CLOVER_URL'],
  'api': 'openai-responses',
  'apiKey': '!cat /run/credentials/mimifit-pi-web.service/clover-api-key',
  'models': [{
    'id': model,
    'name': model + ' via Clover',
    'reasoning': True,
    'input': ['text'],
    'contextWindow': 272000,
    'maxTokens': 128000,
  }],
}}}
settings = {'enabledModels': ['clover/' + model], 'defaultProvider': 'clover', 'defaultModel': model}
for name, value in [('models.json', models), ('settings.json', settings)]:
  path = agent / name
  path.write_text(json.dumps(value, indent=2) + '\n')
  path.chmod(0o600)
PY
chown -R mimifit-pi-web:mimifit-pi-web /var/lib/mimifit-pi-web
rm -f "$base/.current.new"
ln -s "$target" "$base/.current.new"
mv -Tf "$base/.current.new" "$current"
systemctl daemon-reload
systemd-analyze verify "/etc/systemd/system/$SERVICE"
systemctl disable "$SERVICE" >/dev/null 2>&1 || true
! systemctl is-active --quiet "$SERVICE"
[[ "$(systemctl show -p MainPID --value mimifit-pocketbase.service)" == "$pb_pid" ]]
[[ "$(systemctl show -p MainPID --value mimifit-pi-web-canary.service)" == "$current_pi_pid" ]]
[[ "$(systemctl is-active pi-telegram-channel.service || true)" == "$telegram_state" ]]
curl -fsS http://127.0.0.1:8090/api/health >/dev/null
curl -fsS http://127.0.0.1:8093/health | jq -e '.runtime == "pi"' >/dev/null
rm -rf "$unpack"
rm -f "$REMOTE_ARCHIVE"
trap - EXIT
REMOTE
log "final Pi Web release $RID staged, disabled and stopped; production PIDs unchanged"

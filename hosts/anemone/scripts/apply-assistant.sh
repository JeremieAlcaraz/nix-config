#!/usr/bin/env bash
set -euo pipefail
export COPYFILE_DISABLE=1

MODE="${1:-dry-run}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SERVICE_DIR="$ROOT/hosts/anemone/services/mimifit"
# shellcheck disable=SC1091
source "$SERVICE_DIR/assistant-release.conf"
HOST="${MIMIFIT_HOST:-anemone}"
SOURCE_DIR="${MIMIFIT_SOURCE_DIR:-$HOME/c/mimifit}"
RELEASE_ID="${MIMIFIT_ASSISTANT_SOURCE_REF:0:12}-node${MIMIFIT_ASSISTANT_NODE_VERSION}"
REMOTE_ARCHIVE="/tmp/mimifit-assistant-${RELEASE_ID}.tar.gz"
SERVICE="mimifit-assistant.service"
BUILD_ONLY="${MIMIFIT_ASSISTANT_BUILD_ONLY:-0}"
COREPACK_BIN="${MIMIFIT_ASSISTANT_COREPACK_BIN:-/opt/homebrew/bin/corepack}"
NODE_BIN="${MIMIFIT_ASSISTANT_BUILD_NODE_BIN:-/opt/homebrew/bin/node}"
NODE_BIN_DIR="$(dirname "$NODE_BIN")"
export PATH="$NODE_BIN_DIR:$PATH"

log() { printf '[anemone-assistant-apply] %s\n' "$*"; }
need() { command -v "$1" >/dev/null 2>&1 || { echo "missing required command: $1" >&2; exit 127; }; }

case "$MODE" in
  dry-run)
    cat <<EOF_PLAN
DRY RUN: deploy native MimiFit assistant to Anemone
  host:              $HOST
  source repository: $SOURCE_DIR
  source commit:     $MIMIFIT_ASSISTANT_SOURCE_REF
  Node.js:           $MIMIFIT_ASSISTANT_NODE_VERSION ($MIMIFIT_ASSISTANT_NODE_ARCHIVE)
  pnpm:              $MIMIFIT_ASSISTANT_PNPM_VERSION
  release id:        $RELEASE_ID
  service:           $SERVICE
  service user:      mimifit-assistant (non-login)
  bind:              127.0.0.1:$MIMIFIT_ASSISTANT_PORT only
  PocketBase:        $MIMIFIT_ASSISTANT_POCKETBASE_URL
  provider:          server-side OpenAI ($MIMIFIT_ASSISTANT_MODEL)
  secret prerequisite: /etc/mimifit-assistant/assistant.env (root:root 0600)
  persistent data:   none; PocketBase state is untouched
  publication:       separate declarative Tailscale service, not changed by this command
  rollback:          atomic assistant-only release symlink
  build only:        $BUILD_ONLY

Apply would archive the exact reviewed MimiFit commit, install from the locked
pnpm graph, build and whitelist the production assistant artifact, download and
verify the official Node.js runtime, scan the bundle for secret files, upload an
immutable release, atomically switch only /opt/mimifit-assistant/current, and
verify local health. PocketBase is neither migrated nor restarted.

No SSH, download, package, service, Tailscale, secret or data mutation was performed.
EOF_PLAN
    exit 0
    ;;
  apply) ;;
  *) echo "Usage: apply-assistant.sh [dry-run|apply]" >&2; exit 2 ;;
esac

for command in curl git grep jq sha256sum tailscale tar; do need "$command"; done
[[ -x "$NODE_BIN" ]] || { echo "missing required Node.js executable: $NODE_BIN" >&2; exit 127; }
[[ -x "$COREPACK_BIN" ]] || { echo "missing required Corepack executable: $COREPACK_BIN" >&2; exit 127; }
build_node_version="$($NODE_BIN --version)"
build_node_major="${build_node_version#v}"
build_node_major="${build_node_major%%.*}"
[[ "$build_node_major" =~ ^[0-9]+$ && "$build_node_major" -ge 24 ]] || {
  echo "Node.js >=24 is required to build the assistant release" >&2
  exit 1
}
[[ -d "$SOURCE_DIR/.git" ]] || { echo "missing MimiFit Git checkout: $SOURCE_DIR" >&2; exit 1; }
git -C "$SOURCE_DIR" cat-file -e "${MIMIFIT_ASSISTANT_SOURCE_REF}^{commit}" 2>/dev/null || {
  echo "MimiFit assistant source commit is unavailable locally: $MIMIFIT_ASSISTANT_SOURCE_REF" >&2
  exit 1
}

work_dir="$(mktemp -d)"
cleanup() { rm -rf "$work_dir"; }
trap cleanup EXIT
chmod 700 "$work_dir"
mkdir -p "$work_dir/source" "$work_dir/deployed" "$work_dir/bundle/release/app"

git -C "$SOURCE_DIR" archive "$MIMIFIT_ASSISTANT_SOURCE_REF" \
  .npmrc package.json pnpm-lock.yaml pnpm-workspace.yaml assistant \
  | tar -xf - -C "$work_dir/source"

[[ "$(jq -r .packageManager "$work_dir/source/package.json")" == "pnpm@$MIMIFIT_ASSISTANT_PNPM_VERSION" ]] || {
  echo "source packageManager does not match assistant-release.conf" >&2
  exit 1
}
[[ "$(jq -r .engines.node "$work_dir/source/assistant/package.json")" == ">=24" ]] || {
  echo "assistant Node.js engine contract changed" >&2
  exit 1
}
[[ "$(cd "$work_dir/source" && "$COREPACK_BIN" pnpm --version)" == "$MIMIFIT_ASSISTANT_PNPM_VERSION" ]] || {
  echo "Corepack did not resolve pnpm $MIMIFIT_ASSISTANT_PNPM_VERSION from the source packageManager contract" >&2
  exit 1
}

log "installing the exact locked dependency graph and building the assistant"
(
  cd "$work_dir/source"
  "$COREPACK_BIN" pnpm install --frozen-lockfile
  "$COREPACK_BIN" pnpm --filter @mimifit/assistant build
  "$COREPACK_BIN" pnpm --filter @mimifit/assistant --prod deploy --legacy "$work_dir/deployed"
)

install -m 0644 "$work_dir/deployed/package.json" "$work_dir/bundle/release/app/package.json"
cp -a "$work_dir/deployed/dist" "$work_dir/bundle/release/app/dist"
cp -a "$work_dir/deployed/node_modules" "$work_dir/bundle/release/app/node_modules"

node_archive="$work_dir/$MIMIFIT_ASSISTANT_NODE_ARCHIVE"
node_url="https://nodejs.org/dist/v${MIMIFIT_ASSISTANT_NODE_VERSION}/${MIMIFIT_ASSISTANT_NODE_ARCHIVE}"
log "downloading and verifying official Node.js $MIMIFIT_ASSISTANT_NODE_VERSION"
curl --fail --location --retry 3 --silent --show-error "$node_url" --output "$node_archive"
actual_sha="$(sha256sum "$node_archive" | awk '{print $1}')"
[[ "$actual_sha" == "$MIMIFIT_ASSISTANT_NODE_SHA256" ]] || {
  echo "Node.js archive checksum mismatch: expected $MIMIFIT_ASSISTANT_NODE_SHA256, got $actual_sha" >&2
  exit 1
}
tar -xJf "$node_archive" -C "$work_dir"
mv "$work_dir/node-v${MIMIFIT_ASSISTANT_NODE_VERSION}-linux-x64" "$work_dir/bundle/release/node"

printf '%s\n' "$MIMIFIT_ASSISTANT_SOURCE_REF" >"$work_dir/bundle/release/SOURCE_REF"
printf '%s\n' "$MIMIFIT_ASSISTANT_NODE_VERSION" >"$work_dir/bundle/release/NODE_VERSION"
printf '%s\n' "$MIMIFIT_ASSISTANT_NODE_SHA256" >"$work_dir/bundle/release/NODE_ARCHIVE_SHA256"
printf '%s\n' "$MIMIFIT_ASSISTANT_PNPM_VERSION" >"$work_dir/bundle/release/PNPM_VERSION"
printf '%s\n' "$RELEASE_ID" >"$work_dir/bundle/release/RELEASE_ID"
install -m 0755 "$SERVICE_DIR/assistant-preflight.sh" "$work_dir/bundle/release/assistant-preflight.sh"
install -m 0644 "$SERVICE_DIR/mimifit-assistant.service" "$work_dir/bundle/$SERVICE"
find "$work_dir/bundle" -name '._*' -delete

[[ -f "$work_dir/bundle/release/app/dist/src/server.js" ]] || { echo "compiled assistant server is missing" >&2; exit 1; }
[[ -x "$work_dir/bundle/release/node/bin/node" ]] || { echo "Node.js runtime is missing" >&2; exit 1; }
if find "$work_dir/bundle" \( -name '.env' -o -name '.env.*' -o -path '*/app/test/*' -o -path '*/app/src/*.ts' \) -print -quit | grep -q .; then
  find "$work_dir/bundle" \( -name '.env' -o -name '.env.*' -o -path '*/app/test/*' -o -path '*/app/src/*.ts' \) -print >&2
  echo "refusing assistant app bundle containing environment, test or TypeScript source files" >&2
  exit 1
fi
if find "$work_dir/bundle/release/app/node_modules" -type f -name '*.node' -print -quit | grep -q . \
  || find "$work_dir/bundle/release/app/node_modules" -path '*darwin*' -print -quit | grep -q .; then
  echo "refusing platform-specific native dependencies in the portable assistant artifact" >&2
  exit 1
fi
if grep -R -I -E -n 'OPENAI_API_KEY=|sk-[A-Za-z0-9_-]{20,}|MIMIFIT_POCKETBASE_PASSWORD=' "$work_dir/bundle" >/dev/null; then
  echo "refusing assistant bundle containing credential-like material" >&2
  exit 1
fi

log "validating the self-contained production artifact"
MIMIFIT_ASSISTANT_MODE=disabled \
MIMIFIT_ASSISTANT_PORT=18091 \
"$NODE_BIN" "$work_dir/bundle/release/app/dist/src/server.js" >"$work_dir/local-server.log" 2>&1 &
local_pid=$!
local_cleanup() { kill "$local_pid" >/dev/null 2>&1 || true; wait "$local_pid" >/dev/null 2>&1 || true; }
trap 'local_cleanup; cleanup' EXIT
local_health=0
for _ in $(seq 1 50); do
  if curl -fsS --max-time 1 http://127.0.0.1:18091/health 2>/dev/null | jq -e '.status == "ok" and .mode == "disabled" and .canonicalWritesAllowed == false' >/dev/null 2>&1; then
    local_health=1
    break
  fi
  sleep 0.1
done
local_cleanup
trap cleanup EXIT
[[ "$local_health" == 1 ]] || { echo "local assistant artifact health check failed" >&2; exit 1; }
if [[ "$BUILD_ONLY" == 1 ]]; then
  log "build-only validation passed; no SSH, service, secret or Tailscale mutation was performed"
  exit 0
fi
[[ "$BUILD_ONLY" == 0 ]] || { echo "MIMIFIT_ASSISTANT_BUILD_ONLY must be 0 or 1" >&2; exit 2; }

log "uploading candidate assistant release to $HOST"
tar --no-xattrs -C "$work_dir/bundle" -czf - . | tailscale ssh "root@$HOST" "umask 077; cat > '$REMOTE_ARCHIVE'"

log "converging isolated native assistant runtime"
tailscale ssh "root@$HOST" \
  "RELEASE_ID=$(printf '%q' "$RELEASE_ID") NODE_VERSION=$(printf '%q' "$MIMIFIT_ASSISTANT_NODE_VERSION") NODE_SHA=$(printf '%q' "$MIMIFIT_ASSISTANT_NODE_SHA256") SOURCE_REF=$(printf '%q' "$MIMIFIT_ASSISTANT_SOURCE_REF") PNPM_VERSION=$(printf '%q' "$MIMIFIT_ASSISTANT_PNPM_VERSION") PORT=$(printf '%q' "$MIMIFIT_ASSISTANT_PORT") REMOTE_ARCHIVE=$(printf '%q' "$REMOTE_ARCHIVE") SERVICE=$(printf '%q' "$SERVICE") bash -s" <<'REMOTE'
set -euo pipefail

release_root="/opt/mimifit-assistant/releases"
target="$release_root/$RELEASE_ID"
current_link="/opt/mimifit-assistant/current"
config_file="/etc/mimifit-assistant/assistant.env"

[[ -s "$config_file" ]] || { echo "missing assistant environment; run the approved assistant secret sync first" >&2; exit 1; }
[[ "$(stat -c '%U:%G:%a' "$config_file")" == "root:root:600" ]] || {
  echo "assistant environment must be root:root mode 0600" >&2
  exit 1
}

if ! id mimifit-assistant >/dev/null 2>&1; then
  useradd --system --user-group --home-dir /nonexistent --shell /usr/sbin/nologin mimifit-assistant
fi
install -d -o root -g root -m 0755 /opt/mimifit-assistant "$release_root"

unpack="$(mktemp -d /opt/mimifit-assistant/.deploy.XXXXXX)"
trap 'rm -rf "$unpack"; rm -f "$REMOTE_ARCHIVE"' EXIT
tar -xzf "$REMOTE_ARCHIVE" -C "$unpack"
candidate="$unpack/release"

if find "$unpack" -name '._*' -print -quit | grep -q .; then
  echo "refusing release archive containing AppleDouble metadata" >&2
  exit 1
fi
[[ -x "$candidate/node/bin/node" ]]
[[ "$($candidate/node/bin/node --version)" == "v$NODE_VERSION" ]]
grep -qx "$NODE_SHA" "$candidate/NODE_ARCHIVE_SHA256"
grep -qx "$SOURCE_REF" "$candidate/SOURCE_REF"
grep -qx "$PNPM_VERSION" "$candidate/PNPM_VERSION"
grep -qx "$RELEASE_ID" "$candidate/RELEASE_ID"
[[ -f "$candidate/app/dist/src/server.js" ]]
if find "$candidate" \( -name '.env' -o -name '.env.*' -o -path '*/app/test/*' -o -path '*/app/src/*.ts' \) -print -quit | grep -q .; then
  echo "refusing unsafe assistant candidate contents" >&2
  exit 1
fi

if [[ ! -d "$target" ]]; then
  chown -R root:root "$candidate"
  find "$candidate" -type d -exec chmod 0755 {} +
  find "$candidate" -type f -exec chmod 0644 {} +
  chmod 0755 "$candidate/assistant-preflight.sh"
  find "$candidate/node/bin" -type f -exec chmod 0755 {} +
  mv "$candidate" "$target"
else
  grep -qx "$SOURCE_REF" "$target/SOURCE_REF"
  grep -qx "$NODE_VERSION" "$target/NODE_VERSION"
fi

install -m 0644 "$unpack/$SERVICE" "/etc/systemd/system/$SERVICE"
previous="$(readlink -e "$current_link" 2>/dev/null || true)"
was_active=0
if systemctl is-active --quiet "$SERVICE"; then was_active=1; fi

rollback() {
  if [[ -n "$previous" && -d "$previous" ]]; then
    rm -f /opt/mimifit-assistant/.current.rollback
    ln -s "$previous" /opt/mimifit-assistant/.current.rollback
    mv -Tf /opt/mimifit-assistant/.current.rollback "$current_link"
    systemctl daemon-reload
    systemctl restart "$SERVICE" || true
  elif [[ "$was_active" == 1 ]]; then
    systemctl restart "$SERVICE" || true
  else
    systemctl stop "$SERVICE" >/dev/null 2>&1 || true
    rm -f "$current_link"
  fi
}

rollback_armed=1
trap 'status=$?; if [[ "$rollback_armed" == 1 ]]; then rollback; fi; exit "$status"' ERR
rm -f /opt/mimifit-assistant/.current.new
ln -s "$target" /opt/mimifit-assistant/.current.new
mv -Tf /opt/mimifit-assistant/.current.new "$current_link"
systemctl daemon-reload
systemctl enable "$SERVICE" >/dev/null
systemctl restart "$SERVICE"

healthy=0
for _ in $(seq 1 60); do
  if curl -fsS --max-time 2 "http://127.0.0.1:$PORT/health" | jq -e '.status == "ok" and .mode == "openai" and .providerConfigured == true and .canonicalWritesAllowed == false' >/dev/null 2>&1; then
    healthy=1
    break
  fi
  sleep 0.5
done
if [[ "$healthy" != 1 ]]; then
  journalctl -u "$SERVICE" -n 80 --no-pager >&2 || true
  rollback
  echo "assistant health check failed; previous assistant release restored when available" >&2
  exit 1
fi
curl -fsS --max-time 5 http://127.0.0.1:8090/api/health | jq -e '.code == 200' >/dev/null

rollback_armed=0
trap - ERR
rm -rf "$unpack"
rm -f "$REMOTE_ARCHIVE"
trap - EXIT
REMOTE

MIMIFIT_REQUIRE_ASSISTANT_TAILSCALE=0 "$SERVICE_DIR/assistant-check.sh"
log "assistant release $RELEASE_ID is active on loopback; PocketBase was not restarted"

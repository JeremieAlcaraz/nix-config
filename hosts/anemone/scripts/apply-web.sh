#!/usr/bin/env bash
set -euo pipefail
export COPYFILE_DISABLE=1

MODE="${1:-dry-run}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SERVICE_DIR="$ROOT/hosts/anemone/services/mimifit"
# shellcheck disable=SC1091
source "$SERVICE_DIR/web-release.conf"
HOST="${MIMIFIT_HOST:-anemone}"
SOURCE_DIR="${MIMIFIT_SOURCE_DIR:-$HOME/c/mimifit}"
RELEASE_ID="${MIMIFIT_WEB_SOURCE_REF:0:12}"
REMOTE_ARCHIVE="/tmp/mimifit-web-${RELEASE_ID}.tar.gz"
BUILD_ONLY="${MIMIFIT_WEB_BUILD_ONLY:-0}"
COREPACK_BIN="${MIMIFIT_WEB_COREPACK_BIN:-/opt/homebrew/bin/corepack}"
NODE_BIN="${MIMIFIT_WEB_BUILD_NODE_BIN:-/opt/homebrew/bin/node}"
NODE_BIN_DIR="$(dirname "$NODE_BIN")"
export PATH="$NODE_BIN_DIR:$PATH"

log() { printf '[anemone-web-apply] %s\n' "$*"; }
need() { command -v "$1" >/dev/null 2>&1 || { echo "missing required command: $1" >&2; exit 127; }; }

case "$MODE" in
  dry-run)
    cat <<EOF_PLAN
DRY RUN: deploy native MimiFit static web dashboard to Anemone
  host:              $HOST
  source repository: $SOURCE_DIR
  source commit:     $MIMIFIT_WEB_SOURCE_REF
  release id:        $RELEASE_ID
  web server:        caddy (Debian apt package $MIMIFIT_WEB_CADDY_APT_VERSION), non-login system user 'caddy'
  bind:              127.0.0.1:$MIMIFIT_WEB_PORT only
  build config:      VITE_POCKETBASE_URL=$MIMIFIT_WEB_POCKETBASE_URL
                      VITE_MIMIFIT_ASSISTANT_URL=$MIMIFIT_WEB_ASSISTANT_URL
                      VITE_MIMIFIT_DEMO_MODE=$MIMIFIT_WEB_DEMO_MODE
  persistent data:   none; static bundle only
  publication:       separate declarative Tailscale service, not changed by this command
  rollback:          atomic web-only release symlink
  build only:        $BUILD_ONLY

Apply would archive the exact reviewed MimiFit commit, install from the locked
pnpm graph, build the Vite production bundle with build-time-only configuration,
scan it for credential-like material, ensure the Debian caddy package is
installed, upload an immutable release, atomically switch only
/opt/mimifit-web/current, install the declarative Caddyfile, restart caddy and
verify local health. PocketBase and the assistant are neither migrated nor
restarted.

No SSH, download, package, service, Tailscale or secret mutation was performed.
EOF_PLAN
    exit 0
    ;;
  apply) ;;
  *) echo "Usage: apply-web.sh [dry-run|apply]" >&2; exit 2 ;;
esac

for command in curl git grep jq tailscale tar; do need "$command"; done
[[ -x "$NODE_BIN" ]] || { echo "missing required Node.js executable: $NODE_BIN" >&2; exit 127; }
[[ -x "$COREPACK_BIN" ]] || { echo "missing required Corepack executable: $COREPACK_BIN" >&2; exit 127; }
build_node_version="$($NODE_BIN --version)"
build_node_major="${build_node_version#v}"
build_node_major="${build_node_major%%.*}"
[[ "$build_node_major" =~ ^[0-9]+$ && "$build_node_major" -ge 20 ]] || {
  echo "Node.js >=20 is required to build the web release" >&2
  exit 1
}
[[ -d "$SOURCE_DIR/.git" ]] || { echo "missing MimiFit Git checkout: $SOURCE_DIR" >&2; exit 1; }
git -C "$SOURCE_DIR" cat-file -e "${MIMIFIT_WEB_SOURCE_REF}^{commit}" 2>/dev/null || {
  echo "MimiFit web source commit is unavailable locally: $MIMIFIT_WEB_SOURCE_REF" >&2
  exit 1
}
[[ "$MIMIFIT_WEB_DEMO_MODE" == "false" ]] || {
  echo "refusing to build a production web release with demo mode enabled" >&2
  exit 1
}

work_dir="$(mktemp -d)"
cleanup() { rm -rf "$work_dir"; }
trap cleanup EXIT
chmod 700 "$work_dir"
mkdir -p "$work_dir/source" "$work_dir/bundle/release"

git -C "$SOURCE_DIR" archive "$MIMIFIT_WEB_SOURCE_REF" \
  .npmrc package.json pnpm-lock.yaml pnpm-workspace.yaml apps/web \
  | tar -xf - -C "$work_dir/source"

[[ "$(jq -r .packageManager "$work_dir/source/package.json")" == "pnpm@11.18.0" ]] || {
  echo "source packageManager does not match expected pnpm version" >&2
  exit 1
}
[[ "$(cd "$work_dir/source" && "$COREPACK_BIN" pnpm --version)" == "11.18.0" ]] || {
  echo "Corepack did not resolve pnpm 11.18.0 from the source packageManager contract" >&2
  exit 1
}

log "installing the exact locked dependency graph and building the web bundle"
(
  cd "$work_dir/source"
  "$COREPACK_BIN" pnpm install --frozen-lockfile
  VITE_POCKETBASE_URL="$MIMIFIT_WEB_POCKETBASE_URL" \
  VITE_MIMIFIT_ASSISTANT_URL="$MIMIFIT_WEB_ASSISTANT_URL" \
  VITE_MIMIFIT_DEMO_MODE="$MIMIFIT_WEB_DEMO_MODE" \
    "$COREPACK_BIN" pnpm --filter @mimifit/web build
)

cp -a "$work_dir/source/apps/web/dist" "$work_dir/bundle/release/dist"
printf '%s\n' "$MIMIFIT_WEB_SOURCE_REF" >"$work_dir/bundle/release/SOURCE_REF"
printf '%s\n' "$RELEASE_ID" >"$work_dir/bundle/release/RELEASE_ID"
install -m 0644 "$SERVICE_DIR/Caddyfile" "$work_dir/bundle/Caddyfile"
find "$work_dir/bundle" -name '._*' -delete

[[ -f "$work_dir/bundle/release/dist/index.html" ]] || { echo "built web bundle is missing index.html" >&2; exit 1; }
if find "$work_dir/bundle/release/dist" \( -iname '*.env' -o -iname '.env.*' \) -print -quit | grep -q .; then
  echo "refusing web bundle containing environment files" >&2
  exit 1
fi
if grep -R -I -E -n 'owner@mimifit\.invalid|recovery@mimifit\.invalid|MIMIFIT_IMPORT_PASSWORD|AWS_SECRET_ACCESS_KEY|GARAGE_SECRET|OPENAI_API_KEY|sk-proj-' "$work_dir/bundle/release/dist" >/dev/null; then
  echo "refusing web bundle containing credential-like material" >&2
  exit 1
fi

if [[ "$BUILD_ONLY" == 1 ]]; then
  log "build-only validation passed; no SSH, service or Tailscale mutation was performed"
  exit 0
fi
[[ "$BUILD_ONLY" == 0 ]] || { echo "MIMIFIT_WEB_BUILD_ONLY must be 0 or 1" >&2; exit 2; }

log "uploading candidate web release to $HOST"
tar --no-xattrs -C "$work_dir/bundle" -czf - . | tailscale ssh "root@$HOST" "umask 077; cat > '$REMOTE_ARCHIVE'"

log "converging isolated native static web runtime"
tailscale ssh "root@$HOST" \
  "RELEASE_ID=$(printf '%q' "$RELEASE_ID") SOURCE_REF=$(printf '%q' "$MIMIFIT_WEB_SOURCE_REF") PORT=$(printf '%q' "$MIMIFIT_WEB_PORT") ASSISTANT_PORT=$(printf '%q' "$MIMIFIT_WEB_ASSISTANT_BACKEND_PORT") CADDY_APT_VERSION=$(printf '%q' "$MIMIFIT_WEB_CADDY_APT_VERSION") REMOTE_ARCHIVE=$(printf '%q' "$REMOTE_ARCHIVE") bash -s" <<'REMOTE'
set -euo pipefail

release_root="/opt/mimifit-web/releases"
target="$release_root/$RELEASE_ID"
current_link="/opt/mimifit-web/current"

if ! dpkg -s caddy >/dev/null 2>&1; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get update >/dev/null
  apt-get install -y --no-install-recommends caddy >/dev/null
fi
installed_version="$(dpkg-query -W -f='${Version}' caddy)"
[[ "$installed_version" == "$CADDY_APT_VERSION" ]] || {
  echo "unexpected caddy package version: $installed_version (expected $CADDY_APT_VERSION)" >&2
  exit 1
}
id caddy >/dev/null

install -d -o root -g root -m 0755 /opt/mimifit-web "$release_root"

unpack="$(mktemp -d /opt/mimifit-web/.deploy.XXXXXX)"
trap 'rm -rf "$unpack"; rm -f "$REMOTE_ARCHIVE"' EXIT
tar -xzf "$REMOTE_ARCHIVE" -C "$unpack"
candidate="$unpack/release"

if find "$unpack" -name '._*' -print -quit | grep -q .; then
  echo "refusing release archive containing AppleDouble metadata" >&2
  exit 1
fi
grep -qx "$SOURCE_REF" "$candidate/SOURCE_REF"
grep -qx "$RELEASE_ID" "$candidate/RELEASE_ID"
[[ -f "$candidate/dist/index.html" ]]
if find "$candidate/dist" \( -iname '*.env' -o -iname '.env.*' \) -print -quit | grep -q .; then
  echo "refusing unsafe web candidate contents" >&2
  exit 1
fi

if [[ ! -d "$target" ]]; then
  chown -R root:root "$candidate"
  find "$candidate" -type d -exec chmod 0755 {} +
  find "$candidate" -type f -exec chmod 0644 {} +
  mv "$candidate" "$target"
else
  grep -qx "$SOURCE_REF" "$target/SOURCE_REF"
fi

previous="$(readlink -e "$current_link" 2>/dev/null || true)"
caddy_backup="/etc/caddy/Caddyfile.bak.$(date -u +%Y%m%dT%H%M%SZ)"
[[ -f /etc/caddy/Caddyfile ]] && cp /etc/caddy/Caddyfile "$caddy_backup" || true
was_active=0
if systemctl is-active --quiet caddy; then was_active=1; fi

rollback() {
  if [[ -f "$caddy_backup" ]]; then
    cp "$caddy_backup" /etc/caddy/Caddyfile
  fi
  if [[ -n "$previous" && -d "$previous" ]]; then
    rm -f /opt/mimifit-web/.current.rollback
    ln -s "$previous" /opt/mimifit-web/.current.rollback
    mv -Tf /opt/mimifit-web/.current.rollback "$current_link"
  fi
  if [[ "$was_active" == 1 ]]; then
    systemctl restart caddy || true
  else
    systemctl stop caddy >/dev/null 2>&1 || true
  fi
}

rollback_armed=1
trap 'status=$?; if [[ "$rollback_armed" == 1 ]]; then rollback; fi; exit "$status"' ERR
rm -f /opt/mimifit-web/.current.new
ln -s "$target" /opt/mimifit-web/.current.new
mv -Tf /opt/mimifit-web/.current.new "$current_link"
install -m 0644 "$unpack/Caddyfile" /etc/caddy/Caddyfile
/usr/bin/caddy validate --config /etc/caddy/Caddyfile >/dev/null
systemctl enable caddy >/dev/null
systemctl restart caddy

healthy=0
for _ in $(seq 1 40); do
  if [[ "$(curl -sS --max-time 2 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/")" == "200" ]]; then
    healthy=1
    break
  fi
  sleep 0.5
done
if [[ "$healthy" != 1 ]]; then
  journalctl -u caddy -n 80 --no-pager >&2 || true
  rollback
  echo "web health check failed; previous web release restored when available" >&2
  exit 1
fi
curl -fsS --max-time 5 http://127.0.0.1:8090/api/health | jq -e '.code == 200' >/dev/null
curl -fsS --max-time 5 "http://127.0.0.1:$ASSISTANT_PORT/health" | jq -e '.status == "ok" and .runtime == "pi" and .canonicalWritesAllowed == false' >/dev/null

rollback_armed=0
trap - ERR
rm -f "$caddy_backup"
rm -rf "$unpack"
rm -f "$REMOTE_ARCHIVE"
trap - EXIT
REMOTE

MIMIFIT_REQUIRE_WEB_TAILSCALE=0 "$SERVICE_DIR/web-check.sh"
log "web release $RELEASE_ID is active on loopback; PocketBase and the assistant were not restarted"

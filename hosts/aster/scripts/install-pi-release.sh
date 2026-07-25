#!/usr/bin/env bash
set -euo pipefail

CTID="${ASTER_CTID:-112}"
CROCUS_HOST="${ASTER_CROCUS_HOST:-crocus}"
PI_MONO_DIR="${PI_MONO_DIR:-${HOME}/c/pi-mono}"
PI_SOURCE_COMMIT="${ASTER_PI_SOURCE_COMMIT:-$(git -C "$PI_MONO_DIR" rev-parse HEAD)}"
RELEASE_DIR="${PI_RELEASE_DIR:-/tmp/pi-local-release-aster}"
BUILD_DIR="${RELEASE_DIR}/source"
TARBALL_DIR="${RELEASE_DIR}/tarballs"
INSTALL_DIR="${ASTER_PI_INSTALL_DIR:-/opt/pi}"
REMOTE_RELEASE_DIR="${ASTER_PI_REMOTE_RELEASE_DIR:-/tmp/pi-release-aster}"
CROCUS_STAGING_DIR="${ASTER_PI_CROCUS_STAGING_DIR:-/tmp/pi-release-aster-host}"
NODE_VERSION="${ASTER_PI_NODE_VERSION:-22.19.0}"
NODE_PLATFORM="linux-x64"
NODE_ARCHIVE="node-v${NODE_VERSION}-${NODE_PLATFORM}.tar.xz"
NODE_DIR="/opt/node-v${NODE_VERSION}-${NODE_PLATFORM}"
NODE_BIN="${NODE_DIR}/bin"

PACKAGES=(
  "@earendil-works/pi-ai"
  "@earendil-works/pi-tui"
  "@earendil-works/pi-agent-core"
  "@earendil-works/pi-coding-agent"
)

log() { printf '[aster-install-pi-release] %s\n' "$*"; }

require_path() {
  test -e "$1" || { echo "missing: $1" >&2; exit 1; }
}

json_packages() {
  printf '%s\n' "${PACKAGES[@]}" | python3 -c 'import json,sys; print(json.dumps([x.strip() for x in sys.stdin if x.strip()]))'
}

create_install_package_json() {
  local package_json="$1"
  PACKAGES_JSON="$(json_packages)" REMOTE_TARBALL_DIR="${REMOTE_RELEASE_DIR}/tarballs" LOCAL_TARBALL_DIR="${TARBALL_DIR}" python3 - "$package_json" <<'PY'
import json
import os
import sys
from pathlib import Path

out = Path(sys.argv[1])
packages = json.loads(os.environ["PACKAGES_JSON"])
remote_tarball_dir = os.environ["REMOTE_TARBALL_DIR"]
local_tarball_dir = Path(os.environ["LOCAL_TARBALL_DIR"])
files = sorted(p.name for p in local_tarball_dir.glob("*.tgz"))
dependencies = {}
overrides = {}
for package in packages:
    normalized = package.replace("@", "").replace("/", "-")
    match = next((name for name in files if name.startswith(normalized + "-")), None)
    if not match:
        raise SystemExit(f"missing tarball for {package}; found: {', '.join(files) or '<none>'}")
    spec = f"file:{remote_tarball_dir}/{match}"
    dependencies[package] = spec
    overrides[package] = spec
out.write_text(json.dumps({"private": True, "dependencies": dependencies, "overrides": overrides}, indent=2) + "\n")
PY
}

PACKAGE_JSON=""
WORKTREE_ADDED=0
cleanup() {
  [[ -z "$PACKAGE_JSON" ]] || rm -f "$PACKAGE_JSON"
  if [[ "$WORKTREE_ADDED" -eq 1 ]]; then
    git -C "$PI_MONO_DIR" worktree remove --force "$BUILD_DIR" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

log "building deterministic Pi tarballs from commit ${PI_SOURCE_COMMIT}"
require_path "${PI_MONO_DIR}/package.json"
require_path "${PI_MONO_DIR}/node_modules/.bin/tsgo"
git -C "$PI_MONO_DIR" cat-file -e "${PI_SOURCE_COMMIT}^{commit}"
rm -rf "$RELEASE_DIR"
mkdir -p "$RELEASE_DIR" "$TARBALL_DIR"
git -C "$PI_MONO_DIR" worktree add --detach "$BUILD_DIR" "$PI_SOURCE_COMMIT" >/dev/null
WORKTREE_ADDED=1
ln -s "$PI_MONO_DIR/node_modules" "$BUILD_DIR/node_modules"

for package_dir in ai tui agent coding-agent; do
  log "building packages/${package_dir} from committed generated sources"
  (
    cd "$BUILD_DIR/packages/$package_dir"
    npm run clean >/dev/null
    if [[ "$package_dir" == ai ]]; then
      ../../node_modules/.bin/tsgo -p tsconfig.build.json
    else
      npm run build
    fi
    npm pack --ignore-scripts --pack-destination "$TARBALL_DIR" >/dev/null
  )
done

PACKAGE_JSON="$(mktemp)"
create_install_package_json "$PACKAGE_JSON"

log "checking Proxmox CT ${CTID} is running"
ssh "${CROCUS_HOST}" "pct status ${CTID} | grep -q 'status: running'"

log "copying tarballs to crocus staging then CT ${CTID}:${REMOTE_RELEASE_DIR}"
ssh "${CROCUS_HOST}" "rm -rf ${CROCUS_STAGING_DIR} && mkdir -p ${CROCUS_STAGING_DIR}/tarballs"
scp "${TARBALL_DIR}"/*.tgz "${CROCUS_HOST}:${CROCUS_STAGING_DIR}/tarballs/"
ssh "${CROCUS_HOST}" "pct exec ${CTID} -- rm -rf ${REMOTE_RELEASE_DIR} && pct exec ${CTID} -- mkdir -p ${REMOTE_RELEASE_DIR}/tarballs"
for tarball in "${TARBALL_DIR}"/*.tgz; do
  require_path "${tarball}"
  ssh "${CROCUS_HOST}" "pct push ${CTID} ${CROCUS_STAGING_DIR}/tarballs/$(basename "${tarball}") ${REMOTE_RELEASE_DIR}/tarballs/$(basename "${tarball}")"
done

log "ensuring Node.js ${NODE_VERSION} runtime on CT ${CTID}"
ssh "${CROCUS_HOST}" "pct exec ${CTID} -- sh -lc 'set -eu
if [ ! -x ${NODE_BIN}/node ]; then
  tmp=\$(mktemp -d)
  cd \"\$tmp\"
  curl -fsSLO https://nodejs.org/dist/v${NODE_VERSION}/${NODE_ARCHIVE}
  tar -xJf ${NODE_ARCHIVE} -C /opt
  cd /
  rm -rf \"\$tmp\"
fi
${NODE_BIN}/node --version
PATH=${NODE_BIN}:\$PATH ${NODE_BIN}/npm --version
'"

log "creating isolated npm install in ${INSTALL_DIR}"
ssh "${CROCUS_HOST}" "pct exec ${CTID} -- rm -rf ${INSTALL_DIR}.new && pct exec ${CTID} -- mkdir -p ${INSTALL_DIR}.new"
scp "${PACKAGE_JSON}" "${CROCUS_HOST}:${CROCUS_STAGING_DIR}/package.json"
ssh "${CROCUS_HOST}" "pct push ${CTID} ${CROCUS_STAGING_DIR}/package.json ${INSTALL_DIR}.new/package.json"
ssh "${CROCUS_HOST}" "pct exec ${CTID} -- sh -lc 'set -eu
cd ${INSTALL_DIR}.new
PATH=${NODE_BIN}:\$PATH ${NODE_BIN}/npm install --omit=dev --ignore-scripts
cat > pi <<\"SH\"
#!/usr/bin/env sh
exec ${NODE_BIN}/node ${INSTALL_DIR}/node_modules/.bin/pi \"\$@\"
SH
chmod +x pi
${NODE_BIN}/node node_modules/.bin/pi --help >/dev/null 2>&1
rm -rf ${INSTALL_DIR}.previous
if [ -e ${INSTALL_DIR} ]; then mv ${INSTALL_DIR} ${INSTALL_DIR}.previous; fi
mv ${INSTALL_DIR}.new ${INSTALL_DIR}
'"

log "validating installed pi"
ssh "${CROCUS_HOST}" "pct exec ${CTID} -- sh -lc '${INSTALL_DIR}/pi --help >/dev/null 2>&1 && (${INSTALL_DIR}/pi --version >/dev/null 2>&1 || true)'"

log "OK: pi installed in ${INSTALL_DIR} using Node ${NODE_VERSION}"

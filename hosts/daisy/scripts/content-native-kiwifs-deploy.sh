#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: content-native-kiwifs-deploy.sh <ct-host> [dry-run|apply]

Build the pinned linux/amd64 KiwiFS binary declared in the owning
hosts/<ct-host>/services/content/release.conf, verify its SHA-256, sync the declaration,
and install/restart it on the target CT.
EOF
}

CT_HOST="${1:-}"
MODE="${2:-dry-run}"
APP="content"

if [[ -z "${CT_HOST}" ]]; then
  usage >&2
  exit 2
fi
if [[ "${MODE}" != "dry-run" && "${MODE}" != "apply" ]]; then
  usage >&2
  exit 2
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
APP_DIR="$("${ROOT}/hosts/daisy/scripts/resolve-app-dir.sh" "${APP}" "${CT_HOST}")"
RELEASE_CONF="${APP_DIR}/release.conf"
[[ -f "${RELEASE_CONF}" ]] || { echo "Missing ${RELEASE_CONF}" >&2; exit 1; }
# shellcheck disable=SC1090
source "${RELEASE_CONF}"

: "${CONTENT_SOURCE_REPO:?missing CONTENT_SOURCE_REPO in release.conf}"
: "${CONTENT_SOURCE_REF:?missing CONTENT_SOURCE_REF in release.conf}"
: "${CONTENT_SOURCE_TAG:?missing CONTENT_SOURCE_TAG in release.conf}"
: "${CONTENT_BINARY_SHA256_LINUX_AMD64:?missing CONTENT_BINARY_SHA256_LINUX_AMD64 in release.conf}"

SYSTEM_PACKAGES="${CONTENT_NATIVE_SYSTEM_PACKAGES:-ca-certificates curl git jq rsync just python3 python3-pip nodejs npm pandoc chromium}"
NPM_GLOBAL_PACKAGES="${CONTENT_NATIVE_NPM_GLOBAL_PACKAGES:-@marp-team/marp-cli}"
PIP_PACKAGES="${CONTENT_NATIVE_PIP_PACKAGES:-mkdocs mkdocs-material}"
CONTENT_SOURCE_REPO="${CONTENT_SOURCE_REPO_OVERRIDE:-${CONTENT_SOURCE_REPO}}"

cat <<EOF
Daisy Content native KiwiFS deploy plan
  ct_host:          ${CT_HOST}
  mode:             ${MODE}
  source_repo:      ${CONTENT_SOURCE_REPO}
  source_ref:       ${CONTENT_SOURCE_REF}
  source_tag:       ${CONTENT_SOURCE_TAG}
  binary_sha256:    ${CONTENT_BINARY_SHA256_LINUX_AMD64}
  system_packages:  ${SYSTEM_PACKAGES}
  npm_globals:      ${NPM_GLOBAL_PACKAGES}
  pip_packages:     ${PIP_PACKAGES}
EOF

if [[ "${MODE}" != "apply" ]]; then
  cat <<EOF

DRY RUN only. Apply explicitly with:
  just daisy-content-native-deploy ${CT_HOST} apply
EOF
  exit 0
fi

command -v git >/dev/null 2>&1 || { echo "missing git" >&2; exit 1; }
command -v just >/dev/null 2>&1 || { echo "missing just" >&2; exit 1; }
command -v go >/dev/null 2>&1 || { echo "missing go" >&2; exit 1; }
command -v scp >/dev/null 2>&1 || { echo "missing scp" >&2; exit 1; }
command -v tar >/dev/null 2>&1 || { echo "missing tar" >&2; exit 1; }

workdir="$(mktemp -d)"
cleanup() { rm -rf "${workdir}"; }
trap cleanup EXIT

src="${workdir}/j12zcontent"
binary="${src}/dist/kiwifs/kiwifs-linux-amd64"
shared_tar="${workdir}/daisy-apps-shared.tgz"
remote_shared_tar="/tmp/daisy-apps-shared-content-${CONTENT_SOURCE_TAG}.tgz"

shared_dir="${ROOT}/ops/proxmox/lxc-app-host/shared"
if [[ -d "${shared_dir}" ]]; then
  COPYFILE_DISABLE=1 tar --no-xattrs -C "${shared_dir}" -czf "${shared_tar}" .
else
  tar -czf "${shared_tar}" --files-from /dev/null
fi

echo "[deploy] cloning ${CONTENT_SOURCE_REPO} at ${CONTENT_SOURCE_REF}"
git clone --quiet "${CONTENT_SOURCE_REPO}" "${src}"
git -C "${src}" checkout --quiet "${CONTENT_SOURCE_REF}"

echo "[deploy] building linux/amd64 KiwiFS binary from j12zcontent build contract"
(
  cd "${src}"
  KIWIFS_VERSION="${CONTENT_SOURCE_TAG}" just kiwi-build-native
)
actual_sha="$(shasum -a 256 "${binary}" | awk '{print $1}')"
if [[ "${actual_sha}" != "${CONTENT_BINARY_SHA256_LINUX_AMD64}" ]]; then
  echo "KiwiFS binary checksum mismatch: expected ${CONTENT_BINARY_SHA256_LINUX_AMD64}, got ${actual_sha}" >&2
  exit 1
fi

echo "[deploy] syncing app declaration"
"${ROOT}/hosts/daisy/scripts/app-apply.sh" content "${CT_HOST}" apply

echo "[deploy] copying verified binary and shared helpers"
scp "${binary}" "root@${CT_HOST}:/tmp/kiwifs-${CONTENT_SOURCE_TAG}"
scp "${shared_tar}" "root@${CT_HOST}:${remote_shared_tar}"

ssh "root@${CT_HOST}" \
  "CONTENT_SOURCE_TAG='${CONTENT_SOURCE_TAG}' CONTENT_BINARY_SHA256_LINUX_AMD64='${CONTENT_BINARY_SHA256_LINUX_AMD64}' SYSTEM_PACKAGES='${SYSTEM_PACKAGES}' NPM_GLOBAL_PACKAGES='${NPM_GLOBAL_PACKAGES}' PIP_PACKAGES='${PIP_PACKAGES}' REMOTE_SHARED_TAR='${remote_shared_tar}' bash -s" <<'REMOTE'
set -euo pipefail
log() { printf '[remote] %s\n' "$*"; }

log "installing runtime packages"
DEBIAN_FRONTEND=noninteractive apt-get update >/tmp/content-native-apt-update.log 2>&1
DEBIAN_FRONTEND=noninteractive apt-get install -y ${SYSTEM_PACKAGES} >/tmp/content-native-apt-install.log 2>&1
if [[ -n "${NPM_GLOBAL_PACKAGES}" ]]; then
  npm install -g ${NPM_GLOBAL_PACKAGES} --no-audit --no-fund >/tmp/content-native-npm-global.log 2>&1
fi
if [[ -n "${PIP_PACKAGES}" ]]; then
  pip3 install --break-system-packages --no-cache-dir ${PIP_PACKAGES} >/tmp/content-native-pip.log 2>&1
fi

log "syncing shared Daisy app helpers"
install -d -m 0755 -o root -g root /opt/daisy-apps/_shared
tar --no-same-owner -xzf "${REMOTE_SHARED_TAR}" -C /opt/daisy-apps/_shared
find /opt/daisy-apps/_shared -xdev -exec chown -h root:root {} +
find /opt/daisy-apps/_shared -type f -name '*.sh' -exec chmod 0755 {} +

log "installing verified KiwiFS binary"
install -d -m 0755 -o root -g root /opt/daisy-apps/content/bin
install -m 0755 -o root -g root "/tmp/kiwifs-${CONTENT_SOURCE_TAG}" "/opt/daisy-apps/content/bin/kiwifs-${CONTENT_SOURCE_TAG}"
sha256sum "/opt/daisy-apps/content/bin/kiwifs-${CONTENT_SOURCE_TAG}" | grep -q "^${CONTENT_BINARY_SHA256_LINUX_AMD64}  "
ln -sfn "kiwifs-${CONTENT_SOURCE_TAG}" /opt/daisy-apps/content/bin/kiwifs

log "installing systemd units and helper scripts"
install -m 0644 -o root -g root /opt/daisy-apps/content/content.service /etc/systemd/system/content.service
rm -f /opt/daisy-apps/content/content-proxy.service
if systemctl list-unit-files content-proxy.service >/dev/null 2>&1 || [[ -e /etc/systemd/system/content-proxy.service ]]; then
  systemctl disable --now content-proxy.service >/dev/null 2>&1 || true
  rm -f /etc/systemd/system/content-proxy.service
fi
install -m 0644 -o root -g root /opt/daisy-apps/content/content-publish.service /etc/systemd/system/content-publish.service
install -m 0644 -o root -g root /opt/daisy-apps/content/content-publish.timer /etc/systemd/system/content-publish.timer
install -d -m 0755 -o root -g root /opt/daisy-apps/content/scripts
install -m 0755 -o root -g root /opt/daisy-apps/content/content-pull-publish.sh /opt/daisy-apps/content/scripts/content-pull-publish.sh
install -m 0755 -o root -g root /opt/daisy-apps/content/content-publish-status.sh /opt/daisy-apps/content/scripts/content-publish-status.sh
install -m 0755 -o root -g root /opt/daisy-apps/content/content-trigger-publish.sh /opt/daisy-apps/content/scripts/content-trigger-publish.sh
install -m 0755 -o root -g root /opt/daisy-apps/content/content-publish-rollback.sh /opt/daisy-apps/content/scripts/content-publish-rollback.sh
install -m 0755 -o root -g root /opt/daisy-apps/content/content-code-release-activate.sh /opt/daisy-apps/content/scripts/content-code-release-activate.sh
chmod 0755 /opt/daisy-apps/content/prepare-backup-source.sh
chown root:root /opt/daisy-apps/content/prepare-backup-source.sh

log "restarting native Content services"
systemctl daemon-reload
systemctl reset-failed content.service content-publish.service || true
systemctl enable content.service content-publish.timer >/dev/null
systemctl restart content.service
systemctl restart content-publish.timer
sleep 3
/opt/daisy-apps/content/check.sh
REMOTE

echo "[deploy] complete"

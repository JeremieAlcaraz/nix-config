#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: cal-worker-deploy.sh <ct-host> [dry-run|apply]

Build the pinned cal-worker Git revision as a native Linux amd64 binary and
install it with its systemd declaration in the Daisy app CT.
EOF
}

CT_HOST="${1:-}"
MODE="${2:-dry-run}"
[[ -n "${CT_HOST}" ]] || { usage >&2; exit 2; }
[[ "${MODE}" == "dry-run" || "${MODE}" == "apply" ]] || { usage >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
APP_DIR="$("${ROOT}/hosts/daisy/scripts/resolve-app-dir.sh" "cal-worker" "${CT_HOST}")"
# shellcheck disable=SC1091
source "${APP_DIR}/release.conf"

cat <<EOF
cal-worker native deployment
  target:       root@${CT_HOST}
  repository:   ${CAL_WORKER_REPO_URL}
  revision:     ${CAL_WORKER_REF}
  package:      ${CAL_WORKER_GO_PACKAGE}
  expected sha: ${CAL_WORKER_BINARY_SHA256}
  runtime:      native systemd (no OCI runtime)
  mode:         ${MODE}
EOF

if [[ "${MODE}" != "apply" ]]; then
  echo "DRY RUN: no build, remote package, binary, service, or process change was made."
  exit 0
fi

for command in git go ssh scp sha256sum; do
  command -v "${command}" >/dev/null 2>&1 || { echo "missing command: ${command}" >&2; exit 1; }
done

tmp="$(mktemp -d)"
cleanup() { rm -rf "${tmp}"; }
trap cleanup EXIT

git clone --quiet --no-checkout "${CAL_WORKER_REPO_URL}" "${tmp}/source"
git -C "${tmp}/source" checkout --quiet --detach "${CAL_WORKER_REF}"
[[ "$(git -C "${tmp}/source" rev-parse HEAD)" == "${CAL_WORKER_REF}" ]]

(
  cd "${tmp}/source"
  go test ./...
  CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags='-s -w' -o "${tmp}/cal-worker.1" "${CAL_WORKER_GO_PACKAGE}"
  CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags='-s -w' -o "${tmp}/cal-worker.2" "${CAL_WORKER_GO_PACKAGE}"
)
cmp "${tmp}/cal-worker.1" "${tmp}/cal-worker.2"
actual_sha="$(sha256sum "${tmp}/cal-worker.1" | awk '{print $1}')"
[[ "${actual_sha}" == "${CAL_WORKER_BINARY_SHA256}" ]] || {
  echo "binary checksum mismatch: got ${actual_sha}, expected ${CAL_WORKER_BINARY_SHA256}" >&2
  exit 1
}

stage="/tmp/cal-worker-deploy.$$"
ssh -o BatchMode=yes "root@${CT_HOST}" "umask 077; mkdir -p '${stage}'"
scp -q \
  "${tmp}/cal-worker.1" \
  "${APP_DIR}/cal-worker.service" \
  "${APP_DIR}/release.conf" \
  "${APP_DIR}/check.sh" \
  "${APP_DIR}/prepare-backup-source.sh" \
  "${APP_DIR}/process-compose.yml" \
  "root@${CT_HOST}:${stage}/"

ssh -o BatchMode=yes "root@${CT_HOST}" "bash -s -- '${stage}'" <<'REMOTE'
set -euo pipefail
stage="$1"
cleanup() { rm -rf "${stage}"; }
trap cleanup EXIT

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends ca-certificates sqlite3 >/dev/null

if ! id cal-worker >/dev/null 2>&1; then
  useradd --system --home-dir /var/lib/cal-worker --shell /usr/sbin/nologin cal-worker
fi
install -d -m 0750 -o cal-worker -g cal-worker /var/lib/cal-worker
install -d -m 0750 -o root -g cal-worker /etc/cal-worker
install -d -m 0755 -o root -g root /opt/daisy-apps/cal-worker

if [[ -x /usr/local/bin/cal-worker ]]; then
  install -m 0755 /usr/local/bin/cal-worker /usr/local/bin/cal-worker.previous
fi
install -m 0755 "${stage}/cal-worker.1" /usr/local/bin/cal-worker.new
mv -f /usr/local/bin/cal-worker.new /usr/local/bin/cal-worker
install -m 0644 "${stage}/cal-worker.service" /etc/systemd/system/cal-worker.service
install -m 0644 "${stage}/release.conf" /opt/daisy-apps/cal-worker/release.conf
install -m 0755 "${stage}/check.sh" /opt/daisy-apps/cal-worker/check.sh
install -m 0755 "${stage}/prepare-backup-source.sh" /opt/daisy-apps/cal-worker/prepare-backup-source.sh
install -m 0644 "${stage}/process-compose.yml" /opt/daisy-apps/cal-worker/process-compose.yml

systemctl daemon-reload
systemctl enable cal-worker.service >/dev/null
if [[ -s /etc/cal-worker/cal-worker.env ]]; then
  systemctl restart cal-worker.service
else
  echo "cal-worker.env is not installed; service enabled but not started" >&2
fi
REMOTE

echo "OK: native cal-worker ${CAL_WORKER_REF} deployed to ${CT_HOST} (${actual_sha})"

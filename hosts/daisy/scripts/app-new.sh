#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: app-new.sh <app> <port> [--force]

Create a local Daisy app declaration under hosts/daisy/apps/<app>.
This does not create a Proxmox CT and does not touch Tailscale.
EOF
}

APP="${1:-}"
PORT="${2:-}"
FORCE="${3:-}"

if [[ -z "${APP}" || -z "${PORT}" ]]; then
  usage >&2
  exit 2
fi

if [[ ! "${APP}" =~ ^[a-z][a-z0-9-]*$ ]]; then
  echo "Invalid app name: ${APP}. Use lowercase letters, numbers and dashes; start with a letter." >&2
  exit 2
fi

if [[ ! "${PORT}" =~ ^[0-9]+$ ]]; then
  echo "Invalid port: ${PORT}" >&2
  exit 2
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
APP_DIR="${ROOT}/hosts/daisy/apps/${APP}"
TEMPLATE_DIR="${ROOT}/ops/proxmox/lxc-app-host/templates/service"

if [[ -e "${APP_DIR}" && "${FORCE}" != "--force" ]]; then
  echo "Refusing to overwrite existing app directory: ${APP_DIR}" >&2
  echo "Pass --force to overwrite generated template files." >&2
  exit 1
fi

mkdir -p "${APP_DIR}"

render() {
  local src="$1"
  local dst="$2"
  sed \
    -e "s/APP_NAME/${APP}/g" \
    -e "s/APP_PORT/${PORT}/g" \
    "${src}" > "${dst}"
}

render "${TEMPLATE_DIR}/README.md" "${APP_DIR}/README.md"
render "${TEMPLATE_DIR}/process-compose.yml" "${APP_DIR}/process-compose.yml"
render "${TEMPLATE_DIR}/.env.template" "${APP_DIR}/.env.template"
render "${TEMPLATE_DIR}/release.conf" "${APP_DIR}/release.conf"
render "${TEMPLATE_DIR}/check.sh" "${APP_DIR}/check.sh"
chmod +x "${APP_DIR}/check.sh"

cat <<EOF
Created Daisy app scaffold: ${APP_DIR}

Next steps:
1. Review ${APP_DIR}/README.md
2. Replace placeholder runtime command in process-compose.yml
3. Add backup/restore notes before cutover
4. Create the LXC CT explicitly
5. Smoke-test the CT before publishing any Tailscale service
EOF

#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: app-native-node-deploy.sh <app> <ct-host> [dry-run|apply]

Deploy a Daisy native Node app from the source ref declared in the owning
hosts/<ct-host>/services/<app>/release.conf. Ownership is derived from the
first-class Daisy guest inventories and mismatched app/host pairs fail closed.

The helper is intentionally infra-owned:
- source repo/ref, runtime path, install/build commands, and persistent links are declared in release.conf;
- CT-local .env files and persistent data are never copied from the repo;
- app service/check/process-compose files are synced from infra before service restart.
EOF
}

APP="${1:-}"
CT_HOST="${2:-}"
MODE="${3:-dry-run}"

if [[ -z "${APP}" || -z "${CT_HOST}" ]]; then
  usage >&2
  exit 2
fi

if [[ ! "${APP}" =~ ^[a-z][a-z0-9-]*$ ]]; then
  echo "Invalid app name: ${APP}. Use lowercase letters, numbers and dashes; start with a letter." >&2
  exit 2
fi

case "${MODE}" in
  dry-run|apply) ;;
  *) echo "Invalid mode: ${MODE}. Use dry-run or apply." >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
APP_DIR="$("${ROOT}/hosts/daisy/scripts/resolve-app-dir.sh" "${APP}" "${CT_HOST}")"
RELEASE_CONF="${APP_DIR}/release.conf"
REMOTE_BASE="/opt/daisy-apps/${APP}"

[[ -d "${APP_DIR}" ]] || { echo "Missing app directory: ${APP_DIR}" >&2; exit 1; }
[[ -f "${RELEASE_CONF}" ]] || { echo "Missing release config: ${RELEASE_CONF}" >&2; exit 1; }

# shellcheck source=/dev/null
source "${RELEASE_CONF}"

APP_UPPER="$(printf '%s' "${APP}" | tr '[:lower:]-' '[:upper:]_')"
repo_var="${APP_UPPER}_SOURCE_REPO"
ref_var="${APP_UPPER}_SOURCE_REF"
rollback_var="${APP_UPPER}_IMAGE_ROLLBACK"

SOURCE_REPO="${!repo_var:-${NATIVE_NODE_SOURCE_REPO:-}}"
SOURCE_REF="${!ref_var:-${NATIVE_NODE_SOURCE_REF:-}}"
ROLLBACK_IMAGE="${!rollback_var:-}"
RUNTIME_PATH="${NATIVE_NODE_RUNTIME_PATH:-${REMOTE_BASE}/app}"
SYSTEM_PACKAGES="${NATIVE_NODE_SYSTEM_PACKAGES:-nodejs npm git ca-certificates build-essential python3}"
INSTALL_COMMAND="${NATIVE_NODE_INSTALL_COMMAND:-npm ci}"
BUILD_COMMAND="${NATIVE_NODE_BUILD_COMMAND:-npm run build}"
PERSISTENT_LINKS="${NATIVE_NODE_PERSISTENT_LINKS:-}"
SERVICE_UNITS="${NATIVE_NODE_SERVICE_UNITS:-${APP}.service}"
RETIRED_SERVICE_UNITS="${NATIVE_NODE_RETIRED_SERVICE_UNITS:-}"
CHECK_COMMAND="${NATIVE_NODE_CHECK_COMMAND:-${REMOTE_BASE}/check.sh}"

validate_retired_service_units() {
  local retired_unit active_unit
  for retired_unit in ${RETIRED_SERVICE_UNITS}; do
    if [[ ! "${retired_unit}" =~ ^[A-Za-z0-9_.@-]+\.service$ ]]; then
      echo "Invalid retired systemd unit '${retired_unit}' in ${RELEASE_CONF}; use basename-only *.service values" >&2
      exit 2
    fi
    for active_unit in ${SERVICE_UNITS}; do
      if [[ "${retired_unit}" == "${active_unit}" ]]; then
        echo "Invalid native service declaration in ${RELEASE_CONF}: '${retired_unit}' is both active and retired" >&2
        exit 2
      fi
    done
  done
}

: "${SOURCE_REPO:?Missing ${repo_var} or NATIVE_NODE_SOURCE_REPO in ${RELEASE_CONF}}"
: "${SOURCE_REF:?Missing ${ref_var} or NATIVE_NODE_SOURCE_REF in ${RELEASE_CONF}}"
validate_retired_service_units

cat <<EOF
Daisy native Node deploy plan
  app:              ${APP}
  ct_host:          ${CT_HOST}
  mode:             ${MODE}
  source_repo:      ${SOURCE_REPO}
  source_ref:       ${SOURCE_REF}
  remote_base:      ${REMOTE_BASE}
  runtime_path:     ${RUNTIME_PATH}
  system_packages:  ${SYSTEM_PACKAGES}
  install_command:  ${INSTALL_COMMAND}
  build_command:    ${BUILD_COMMAND}
  persistent_links: ${PERSISTENT_LINKS:-<none>}
  service_units:    ${SERVICE_UNITS}
  retired_units:    ${RETIRED_SERVICE_UNITS:-<none>}
  check_command:    ${CHECK_COMMAND}
  rollback_image:   ${ROLLBACK_IMAGE:-<none>}
EOF

if [[ "${MODE}" != "apply" ]]; then
  cat <<EOF

DRY RUN only. Apply explicitly with:
  just daisy-native-node-deploy ${APP} ${CT_HOST} apply
EOF
  exit 0
fi

command -v git >/dev/null 2>&1 || { echo "git missing locally" >&2; exit 1; }
command -v tar >/dev/null 2>&1 || { echo "tar missing locally" >&2; exit 1; }
SSH_TRANSPORT="${DAISY_SSH_TRANSPORT:-ssh}"
case "${SSH_TRANSPORT}" in
  ssh) command -v scp >/dev/null 2>&1 || { echo "scp missing locally" >&2; exit 1; } ;;
  tailscale) command -v tailscale >/dev/null 2>&1 || { echo "tailscale missing locally" >&2; exit 1; } ;;
  *) echo "Invalid DAISY_SSH_TRANSPORT: ${SSH_TRANSPORT} (expected ssh or tailscale)" >&2; exit 2 ;;
esac

remote_exec() {
  if [[ "${SSH_TRANSPORT}" == "tailscale" ]]; then
    tailscale ssh "root@${CT_HOST}" "$@"
  else
    ssh -o BatchMode=yes -o ConnectTimeout=10 "root@${CT_HOST}" "$@"
  fi
}

remote_copy() {
  local source="$1"
  local destination="$2"
  if [[ "${SSH_TRANSPORT}" == "tailscale" ]]; then
    tar -C "$(dirname "${source}")" -czf - "$(basename "${source}")" |
      tailscale ssh "root@${CT_HOST}" "mkdir -p \"$(dirname "${destination}")\" && tar -xzf - -C \"$(dirname "${destination}")\" && mv \"$(dirname "${destination}")/$(basename "${source}")\" \"${destination}\""
  else
    scp -q "${source}" "root@${CT_HOST}:${destination}"
  fi
}

workdir="$(mktemp -d)"
# shellcheck disable=SC2329 # Invoked indirectly by the EXIT trap.
cleanup() { rm -rf "${workdir}"; }
trap cleanup EXIT

src_dir="${workdir}/source"
source_tar="${workdir}/${APP}-source.tgz"
infra_tar="${workdir}/${APP}-infra.tgz"
shared_tar="${workdir}/daisy-apps-shared.tgz"
remote_source_tar="/tmp/${APP}-source-${SOURCE_REF}.tgz"
remote_infra_tar="/tmp/${APP}-infra-${SOURCE_REF}.tgz"
remote_shared_tar="/tmp/daisy-apps-shared-${SOURCE_REF}.tgz"
remote_deploy_marker="${REMOTE_BASE}/.last-native-node-deploy"
deploy_id="${SOURCE_REF}-$(date -u +%Y%m%dT%H%M%SZ)-$$"

printf '[deploy] cloning %s at %s\n' "${SOURCE_REPO}" "${SOURCE_REF}"
git clone --quiet "${SOURCE_REPO}" "${src_dir}"
git -C "${src_dir}" checkout --quiet "${SOURCE_REF}"
actual_ref="$(git -C "${src_dir}" rev-parse HEAD)"
if [[ "${actual_ref}" != "${SOURCE_REF}" ]]; then
  echo "Checked out ${actual_ref}, expected exact ref ${SOURCE_REF}" >&2
  exit 1
fi

printf '[deploy] creating source artifact\n'
COPYFILE_DISABLE=1 tar -C "${src_dir}" \
  --exclude .git \
  --exclude node_modules \
  --exclude dist \
  --exclude .cache \
  --exclude .env \
  --exclude '.env.*' \
  -czf "${source_tar}" .

printf '[deploy] creating infra app artifact\n'
COPYFILE_DISABLE=1 tar -C "${APP_DIR}" \
  --exclude .env \
  --exclude '.env.*' \
  -czf "${infra_tar}" .

shared_dir="${ROOT}/ops/proxmox/lxc-app-host/shared"
if [[ -d "${shared_dir}" ]]; then
  printf '[deploy] creating shared LXC app host artifact\n'
  COPYFILE_DISABLE=1 tar -C "${shared_dir}" -czf "${shared_tar}" .
else
  tar -C "${workdir}" -czf "${shared_tar}" --files-from /dev/null
fi

printf '[deploy] copying artifacts to %s via %s\n' "${CT_HOST}" "${SSH_TRANSPORT}"
remote_copy "${source_tar}" "${remote_source_tar}"
remote_copy "${infra_tar}" "${remote_infra_tar}"
remote_copy "${shared_tar}" "${remote_shared_tar}"

remote_script="${workdir}/remote.sh"
cat > "${remote_script}" <<'REMOTE'
set -euo pipefail

log() { printf '[remote] %s\n' "$*"; }

lock_path="/run/daisy-native-node-deploy-${APP}.lock"
exec 9>"${lock_path}"
if ! flock -n 9; then
  rm -f "${REMOTE_SOURCE_TAR}" "${REMOTE_INFRA_TAR}" "${REMOTE_SHARED_TAR}" || true
  echo "Another native Node deploy is already running for ${APP} (${lock_path})" >&2
  exit 75
fi
log "acquired deploy lock ${lock_path}"

log "syncing shared Daisy app files to /opt/daisy-apps/_shared"
mkdir -p /opt/daisy-apps/_shared
tar --no-same-owner -xzf "${REMOTE_SHARED_TAR}" -C /opt/daisy-apps/_shared
find /opt/daisy-apps/_shared -xdev -exec chown -h root:root {} +
find /opt/daisy-apps/_shared -type f -name '*.sh' -exec chmod +x {} +

log "syncing infra files to ${REMOTE_BASE}"
mkdir -p "${REMOTE_BASE}"
chown root:root "${REMOTE_BASE}"
tar --no-same-owner -xzf "${REMOTE_INFRA_TAR}" -C "${REMOTE_BASE}"
while IFS= read -r entry; do
  clean_entry="${entry#./}"
  [[ -z "${clean_entry}" || "${clean_entry}" == "." ]] && continue
  target_path="${REMOTE_BASE}/${clean_entry}"
  if [[ -e "${target_path}" || -L "${target_path}" ]]; then
    chown -h root:root "${target_path}" || true
  fi
done < <(tar -tzf "${REMOTE_INFRA_TAR}")
chmod +x "${REMOTE_BASE}/check.sh" 2>/dev/null || true

if [[ -n "${RETIRED_SERVICE_UNITS}" ]]; then
  log "retiring obsolete systemd units: ${RETIRED_SERVICE_UNITS}"
  for unit in ${RETIRED_SERVICE_UNITS}; do
    systemctl stop "${unit}" 2>/dev/null || true
    systemctl disable "${unit}" 2>/dev/null || true
    rm -f "/etc/systemd/system/${unit}" "${REMOTE_BASE}/${unit}"
  done
  systemctl daemon-reload || true
  systemctl reset-failed ${RETIRED_SERVICE_UNITS} 2>/dev/null || true
fi

if [[ -n "${SYSTEM_PACKAGES}" ]]; then
  log "installing system packages: ${SYSTEM_PACKAGES}"
  apt-get update >/dev/null
  # shellcheck disable=SC2086
  DEBIAN_FRONTEND=noninteractive apt-get install -y ${SYSTEM_PACKAGES} >/tmp/${APP}-native-node-apt.log 2>&1
fi

staging_path="${REMOTE_BASE}/.deploy-${APP}-$(date +%s)-$$"
previous_path="${REMOTE_BASE}/.previous-app"
unit_backup_dir="${REMOTE_BASE}/.previous-units"

pre_swap_failure() {
  local status=$?
  log "deploy failed before runtime swap; cleaning staging and restarting currently installed service units"
  rm -rf "${staging_path}" || true
  systemctl daemon-reload || true
  # shellcheck disable=SC2086
  systemctl restart ${SERVICE_UNITS} || true
  exit "${status}"
}
trap pre_swap_failure ERR

log "preparing staging runtime path ${staging_path}"
rm -rf "${staging_path}"
mkdir -p "${staging_path}"
tar --no-same-owner -xzf "${REMOTE_SOURCE_TAR}" -C "${staging_path}"
find "${staging_path}" -xdev -exec chown -h root:root {} +

if [[ -n "${PERSISTENT_LINKS}" ]]; then
  for link_spec in ${PERSISTENT_LINKS}; do
    link_name="${link_spec%%:*}"
    target_name="${link_spec#*:}"
    if [[ -z "${link_name}" || -z "${target_name}" || ( "${link_name}" == "${target_name}" && "${link_spec}" != *:* ) ]]; then
      echo "Invalid persistent link spec: ${link_spec}; expected <link>:<target-under-remote-base>" >&2
      exit 1
    fi
    mkdir -p "${REMOTE_BASE}/${target_name}"
    rm -rf "${staging_path}/${link_name}"
    ln -s "../${target_name}" "${staging_path}/${link_name}"
    log "linked ${staging_path}/${link_name} -> ../${target_name}"
  done
fi

log "stopping services before dependency install to reduce memory pressure: ${SERVICE_UNITS}"
# shellcheck disable=SC2086
systemctl stop ${SERVICE_UNITS} || true

log "install command: ${INSTALL_COMMAND}"
(cd "${staging_path}" && bash -lc "${INSTALL_COMMAND}")

if [[ -n "${BUILD_COMMAND}" ]]; then
  log "build command: ${BUILD_COMMAND}"
  (cd "${staging_path}" && bash -lc "${BUILD_COMMAND}")
fi

trap - ERR

log "backing up current runtime and systemd units"
rm -rf "${previous_path}" "${unit_backup_dir}"
mkdir -p "${unit_backup_dir}"
for unit in ${SERVICE_UNITS}; do
  if [[ -f "/etc/systemd/system/${unit}" ]]; then
    cp -a "/etc/systemd/system/${unit}" "${unit_backup_dir}/${unit}"
  fi
done

log "swapping ${staging_path} into ${RUNTIME_PATH}"
if [[ -e "${RUNTIME_PATH}" || -L "${RUNTIME_PATH}" ]]; then
  mv "${RUNTIME_PATH}" "${previous_path}"
  find "${previous_path}" -xdev -exec chown -h root:root {} +
fi
mv "${staging_path}" "${RUNTIME_PATH}"

post_swap_rollback() {
  local status=$?
  local failed_path="${REMOTE_BASE}/.failed-app-$(date +%s)"
  log "deploy failed after runtime swap; rolling back to ${previous_path}"
  # shellcheck disable=SC2086
  systemctl stop ${SERVICE_UNITS} || true

  for unit in ${SERVICE_UNITS}; do
    if [[ -f "${unit_backup_dir}/${unit}" ]]; then
      install -m 0644 "${unit_backup_dir}/${unit}" "/etc/systemd/system/${unit}"
    fi
  done
  systemctl daemon-reload || true

  if [[ -e "${RUNTIME_PATH}" || -L "${RUNTIME_PATH}" ]]; then
    rm -rf "${failed_path}"
    mv "${RUNTIME_PATH}" "${failed_path}"
    log "moved failed runtime to ${failed_path}"
  fi

  if [[ -e "${previous_path}" || -L "${previous_path}" ]]; then
    mv "${previous_path}" "${RUNTIME_PATH}"
    log "restored previous runtime to ${RUNTIME_PATH}"
  else
    log "no previous runtime was available to restore"
  fi

  # shellcheck disable=SC2086
  systemctl restart ${SERVICE_UNITS} || true
  sleep 5
  # shellcheck disable=SC2086
  systemctl is-active ${SERVICE_UNITS} || true
  rm -f "${REMOTE_SOURCE_TAR}" "${REMOTE_INFRA_TAR}" "${REMOTE_SHARED_TAR}" || true
  exit "${status}"
}
trap post_swap_rollback ERR

log "installing systemd units: ${SERVICE_UNITS}"
for unit in ${SERVICE_UNITS}; do
  if [[ ! -f "${REMOTE_BASE}/${unit}" ]]; then
    echo "Declared unit not found after infra sync: ${REMOTE_BASE}/${unit}" >&2
    exit 1
  fi
  install -m 0644 "${REMOTE_BASE}/${unit}" "/etc/systemd/system/${unit}"
done
systemctl daemon-reload

log "restarting services: ${SERVICE_UNITS}"
# shellcheck disable=SC2086
systemctl restart ${SERVICE_UNITS}
sleep 5
# shellcheck disable=SC2086
systemctl is-active ${SERVICE_UNITS}

log "running check: ${CHECK_COMMAND}"
bash -lc "${CHECK_COMMAND}"

trap - ERR
rm -f "${REMOTE_SOURCE_TAR}" "${REMOTE_INFRA_TAR}" "${REMOTE_SHARED_TAR}"
rm -rf "${unit_backup_dir}"
printf '%s\n' "${DEPLOY_ID}" > "${REMOTE_DEPLOY_MARKER}.tmp"
mv "${REMOTE_DEPLOY_MARKER}.tmp" "${REMOTE_DEPLOY_MARKER}"
log "recorded successful deploy ${DEPLOY_ID}"
log "deploy complete"
REMOTE

printf '[deploy] applying on remote host\n'
remote_env=(
  "APP=$(printf '%q' "${APP}")"
  "REMOTE_BASE=$(printf '%q' "${REMOTE_BASE}")"
  "RUNTIME_PATH=$(printf '%q' "${RUNTIME_PATH}")"
  "SYSTEM_PACKAGES=$(printf '%q' "${SYSTEM_PACKAGES}")"
  "INSTALL_COMMAND=$(printf '%q' "${INSTALL_COMMAND}")"
  "BUILD_COMMAND=$(printf '%q' "${BUILD_COMMAND}")"
  "PERSISTENT_LINKS=$(printf '%q' "${PERSISTENT_LINKS}")"
  "SERVICE_UNITS=$(printf '%q' "${SERVICE_UNITS}")"
  "RETIRED_SERVICE_UNITS=$(printf '%q' "${RETIRED_SERVICE_UNITS}")"
  "CHECK_COMMAND=$(printf '%q' "${CHECK_COMMAND}")"
  "REMOTE_SOURCE_TAR=$(printf '%q' "${remote_source_tar}")"
  "REMOTE_INFRA_TAR=$(printf '%q' "${remote_infra_tar}")"
  "REMOTE_SHARED_TAR=$(printf '%q' "${remote_shared_tar}")"
  "REMOTE_DEPLOY_MARKER=$(printf '%q' "${remote_deploy_marker}")"
  "DEPLOY_ID=$(printf '%q' "${deploy_id}")"
)
remote_cmd="${remote_env[*]} bash -s"

if remote_exec "${remote_cmd}" < "${remote_script}"; then
  exit 0
else
  ssh_status=$?
fi

# A closed SSH transport can occur after the remote deployment finished. Never
# infer success from it: reconnect and require both this deployment's marker and
# the configured remote check to pass.
if [[ "${ssh_status}" -ne 255 ]]; then
  exit "${ssh_status}"
fi

printf -v marker_q '%q' "${remote_deploy_marker}"
printf -v deploy_id_q '%q' "${deploy_id}"
printf -v check_command_q '%q' "${CHECK_COMMAND}"
verify_command="test -r ${marker_q} && test \"\$(cat ${marker_q})\" = ${deploy_id_q} && bash -lc ${check_command_q}"

echo "[deploy] SSH transport closed; verifying remote completion for ${deploy_id}" >&2
for attempt in 1 2 3; do
  if remote_exec "${verify_command}"; then
    echo "[deploy] remote completion verified after SSH transport loss" >&2
    exit 0
  fi
  if [[ "${attempt}" -lt 3 ]]; then
    sleep 2
  fi
done

echo "[deploy] outcome unknown: SSH transport closed and remote completion could not be verified." >&2
echo "[deploy] Do not blindly retry. Verify with: just daisy-app-check ${APP} ${CT_HOST}" >&2
exit 75

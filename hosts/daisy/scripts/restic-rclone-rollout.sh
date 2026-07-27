#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: restic-rclone-rollout.sh <canary|all|ct-host> [audit|dry-run|apply|rollback]

Manages the pinned rclone runtime and gdrive_capsule configuration for active
Daisy Restic CTs. The default mode is dry-run. The intentionally paused
Gardenia/Twenty CT is not a valid target.

Examples:
  ./hosts/daisy/scripts/restic-rclone-rollout.sh canary audit
  ./hosts/daisy/scripts/restic-rclone-rollout.sh canary dry-run
  ./hosts/daisy/scripts/restic-rclone-rollout.sh canary apply
  ./hosts/daisy/scripts/restic-rclone-rollout.sh azalea rollback
EOF
}

TARGET="${1:-canary}"
MODE="${2:-dry-run}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SECRETS_FILE="${DAISY_SECRETS_FILE:-${ROOT}/hosts/daisy/secrets/daisy.yaml}"
GUEST_INDEX_HELPER="${DAISY_GUEST_INDEX_HELPER:-$ROOT/scripts/inventory/derive-daisy-guest-index.py}"

RCLONE_VERSION="1.74.4"
RCLONE_ARCHIVE="rclone-v${RCLONE_VERSION}-linux-amd64.zip"
RCLONE_URL="https://downloads.rclone.org/v${RCLONE_VERSION}/${RCLONE_ARCHIVE}"
RCLONE_SHA256="fe435e0c36228e7c2f116a8701f01127bb1f694005fc11d1f27186c8bca4115d"
RESTIC_PASSWORD_PATH="${DAISY_RESTIC_PASSWORD_FILE:-/root/.config/restic/password}"
RCLONE_PATH_OVERRIDE="${DAISY_RCLONE_PATH:-}"
[[ "$RESTIC_PASSWORD_PATH" == /* ]] || { echo "DAISY_RESTIC_PASSWORD_FILE must be absolute" >&2; exit 2; }
[[ -z "$RCLONE_PATH_OVERRIDE" || "$RCLONE_PATH_OVERRIDE" =~ ^[a-z][a-z0-9-]*$ ]] || {
  echo "DAISY_RCLONE_PATH must be a simple lowercase path" >&2
  exit 2
}

# Active backup CTs are derived from first-class inventories. Stopped hosts such
# as Gardenia remain visible in the full guest index but are excluded here.
[[ -x "$GUEST_INDEX_HELPER" ]] || { echo "missing Daisy guest index helper: $GUEST_INDEX_HELPER" >&2; exit 1; }
active_target_output="$("$GUEST_INDEX_HELPER" --root "$ROOT" --hypervisor daisy --format active-backup-targets)"
ACTIVE_TARGETS=()
while IFS= read -r entry; do
  [[ -n "$entry" ]] && ACTIVE_TARGETS+=("$entry")
done <<<"$active_target_output"

case "${MODE}" in
  audit|dry-run|apply|rollback) ;;
  *) usage >&2; exit 2 ;;
esac

resolve_targets() {
  TARGET_ENTRIES=()
  case "${TARGET}" in
    canary)
      local entry
      for entry in "${ACTIVE_TARGETS[@]}"; do
        if [[ "$entry" == "azalea:content" ]]; then
          TARGET_ENTRIES=("$entry")
          return
        fi
      done
      echo "Configured canary azalea/content is not an active Daisy backup target." >&2
      exit 2
      ;;
    all) TARGET_ENTRIES=("${ACTIVE_TARGETS[@]}") ;;
    gardenia|twenty)
      echo "Gardenia/Twenty is intentionally paused and cannot be targeted." >&2
      exit 2
      ;;
    *)
      local entry
      for entry in "${ACTIVE_TARGETS[@]}"; do
        if [[ "${entry%%:*}" == "${TARGET}" ]]; then
          TARGET_ENTRIES=("${entry}")
          return
        fi
      done
      echo "Unknown or inactive Daisy backup target: ${TARGET}" >&2
      exit 2
      ;;
  esac
}

remote_audit() {
  local host="$1"
  local app="$2"
  ssh -o BatchMode=yes -o ConnectTimeout=10 "root@${host}" "APP='${app}' python3 -" <<'PY'
import configparser
import json
import os
import pathlib
import subprocess

path = pathlib.Path("/root/.config/rclone/rclone.conf")
config = configparser.RawConfigParser()
config.read(path)
remote = config["gdrive_capsule"]
token = {}
try:
    token = json.loads(remote.get("token", "{}"))
except Exception:
    pass

def first_line(*args):
    try:
        return subprocess.check_output(args, text=True, stderr=subprocess.DEVNULL).splitlines()[0]
    except Exception:
        return "unknown"

print(f"host={os.uname().nodename}")
print(f"app={os.environ['APP']}")
print(f"rclone={first_line('rclone', 'version')}")
print(f"rclone_path={first_line('sh', '-c', 'command -v rclone')}")
print(f"restic={first_line('restic', 'version')}")
print(f"client_id={'set' if remote.get('client_id', '').strip() else 'public-default'}")
print(f"client_secret={'set' if remote.get('client_secret', '').strip() else 'public-default'}")
print(f"token_expiry={token.get('expiry', 'unknown')}")
print(f"pacer_min_sleep={remote.get('pacer_min_sleep', 'default')}")
print(f"pacer_burst={remote.get('pacer_burst', 'default')}")
print(f"config_mode={oct(path.stat().st_mode & 0o777)}")
PY
}

sha256_check() {
  local file="$1"
  if command -v sha256sum >/dev/null 2>&1; then
    printf '%s  %s\n' "${RCLONE_SHA256}" "${file}" | sha256sum -c - >/dev/null
  else
    [[ "$(shasum -a 256 "${file}" | awk '{print $1}')" == "${RCLONE_SHA256}" ]]
  fi
}

prepare_artifacts() {
  command -v curl >/dev/null
  command -v unzip >/dev/null
  command -v sops >/dev/null
  command -v yq >/dev/null
  command -v jq >/dev/null
  [[ -f "${SECRETS_FILE}" ]] || {
    echo "Missing encrypted Daisy secrets file: ${SECRETS_FILE}" >&2
    echo "Create it from hosts/daisy/secrets/daisy.yaml.example before apply." >&2
    exit 1
  }

  TMP_DIR="$(mktemp -d)"
  trap 'rm -rf "${TMP_DIR:-}"' EXIT
  chmod 0700 "${TMP_DIR}"

  curl -fsSLo "${TMP_DIR}/${RCLONE_ARCHIVE}" "${RCLONE_URL}"
  sha256_check "${TMP_DIR}/${RCLONE_ARCHIVE}"
  unzip -q "${TMP_DIR}/${RCLONE_ARCHIVE}" -d "${TMP_DIR}/unpacked"
  RCLONE_BINARY="$(find "${TMP_DIR}/unpacked" -type f -name rclone -perm -u+x | head -n1)"
  [[ -n "${RCLONE_BINARY}" ]]

  sops -d "${SECRETS_FILE}" >"${TMP_DIR}/daisy.yaml"
  chmod 0600 "${TMP_DIR}/daisy.yaml"

  CLIENT_ID="$(yq -er '.rclone.gdrive_capsule.client_id' "${TMP_DIR}/daisy.yaml")"
  CLIENT_SECRET="$(yq -er '.rclone.gdrive_capsule.client_secret' "${TMP_DIR}/daisy.yaml")"
  TOKEN_JSON="$(yq -er '.rclone.gdrive_capsule.token_json' "${TMP_DIR}/daisy.yaml")"
  ROOT_FOLDER_ID="$(yq -er '.rclone.gdrive_capsule.root_folder_id' "${TMP_DIR}/daisy.yaml")"
  PACER_MIN_SLEEP="$(yq -er '.rclone.gdrive_capsule.pacer_min_sleep // "200ms"' "${TMP_DIR}/daisy.yaml")"
  PACER_BURST="$(yq -er '.rclone.gdrive_capsule.pacer_burst // 1' "${TMP_DIR}/daisy.yaml")"

  jq -e 'type == "object" and (.refresh_token | type == "string" and length > 0)' <<<"${TOKEN_JSON}" >/dev/null

  cat >"${TMP_DIR}/rclone.conf" <<EOF
[gdrive_capsule]
type = drive
client_id = ${CLIENT_ID}
client_secret = ${CLIENT_SECRET}
scope = drive
token = ${TOKEN_JSON}
team_drive =
root_folder_id = ${ROOT_FOLDER_ID}
pacer_min_sleep = ${PACER_MIN_SLEEP}
pacer_burst = ${PACER_BURST}
EOF
  chmod 0600 "${TMP_DIR}/rclone.conf" "${RCLONE_BINARY}"
}

apply_target() {
  local host="$1"
  local app="$2"
  local repo_path="${3:-$app}"
  local stage="/tmp/daisy-rclone-rollout.$$"

  ssh -o BatchMode=yes "root@${host}" "umask 077; mkdir -p '${stage}'"
  scp -q -p "${RCLONE_BINARY}" "root@${host}:${stage}/rclone"
  scp -q -p "${TMP_DIR}/rclone.conf" "root@${host}:${stage}/rclone.conf"

  ssh -o BatchMode=yes "root@${host}" "bash -s -- '${stage}' '${RCLONE_VERSION}' '${app}' '${repo_path}' '${RESTIC_PASSWORD_PATH}'" <<'REMOTE'
set -euo pipefail
stage="$1"
version="$2"
app="$3"
repo_path="$4"
restic_password_file="$5"
cleanup() { rm -rf "${stage}"; }
trap cleanup EXIT

install -d -m 0700 /root/.config/rclone
config=/root/.config/rclone/rclone.conf
config_backup=/root/.config/rclone/rclone.conf.pre-daisy-oauth
config_absent_marker=/root/.config/rclone/.rclone.conf.pre-daisy-oauth-absent
if [[ ! -e "$config_backup" && ! -e "$config_absent_marker" ]]; then
  if [[ -e "$config" ]]; then
    cp -a "$config" "$config_backup"
  else
    touch "$config_absent_marker"
  fi
fi

binary=/usr/local/bin/rclone
binary_backup=/usr/local/bin/rclone.pre-daisy-oauth
binary_absent_marker=/usr/local/bin/.rclone.pre-daisy-oauth-absent
if [[ ! -e "${binary_backup}" && ! -e "${binary_absent_marker}" ]]; then
  if [[ -e "${binary}" || -L "${binary}" ]]; then
    cp -a "${binary}" "${binary_backup}"
  else
    touch "${binary_absent_marker}"
  fi
fi
rm -f "${binary}"
install -m 0755 "${stage}/rclone" "${binary}"
install -m 0600 "${stage}/rclone.conf" /root/.config/rclone/rclone.conf

rclone version | sed -n '1p' | grep -Fx "rclone v${version}"
timeout 90 rclone mkdir "gdrive_capsule:${repo_path}"
timeout 90 rclone lsf "gdrive_capsule:${repo_path}" --max-depth 1 >/dev/null
marker=".daisy-oauth-smoke-$(date +%s)-$$"
timeout 90 rclone touch "gdrive_capsule:${repo_path}/${marker}"
timeout 90 rclone deletefile "gdrive_capsule:${repo_path}/${marker}"
if timeout 90 rclone lsf "gdrive_capsule:${repo_path}" --files-only 2>/dev/null | grep -Fxq config; then
  timeout 90 env RESTIC_PASSWORD_FILE="$restic_password_file" \
    restic snapshots --no-lock --repo "rclone:gdrive_capsule:${repo_path}" --compact >/dev/null
else
  echo "Restic repository is not initialized yet; rclone write smoke passed."
fi
REMOTE
}

rollback_target() {
  local host="$1"
  local app="$2"
  local repo_path="${3:-$app}"
  ssh -o BatchMode=yes "root@${host}" "bash -s -- '${app}' '${repo_path}' '${RESTIC_PASSWORD_PATH}'" <<'REMOTE'
set -euo pipefail
app="$1"
repo_path="$2"
restic_password_file="$3"
config=/root/.config/rclone/rclone.conf
backup=/root/.config/rclone/rclone.conf.pre-daisy-oauth
absent_marker=/root/.config/rclone/.rclone.conf.pre-daisy-oauth-absent
if [[ -f "$backup" ]]; then
  install -m 0600 "$backup" "$config"
elif [[ -e "$absent_marker" ]]; then
  rm -f "$config"
else
  echo "Missing rollback config or absent-state marker" >&2
  exit 1
fi

binary=/usr/local/bin/rclone
binary_backup=/usr/local/bin/rclone.pre-daisy-oauth
binary_absent_marker=/usr/local/bin/.rclone.pre-daisy-oauth-absent
rm -f "${binary}"
if [[ -e "${binary_backup}" || -L "${binary_backup}" ]]; then
  cp -a "${binary_backup}" "${binary}"
elif [[ ! -e "${binary_absent_marker}" ]]; then
  echo "Warning: no pre-rollout rclone binary state marker; leaving /usr/local/bin/rclone absent." >&2
fi
hash -r
rclone version | sed -n '1p'
if [[ -f "$config" ]]; then
  timeout 90 rclone lsf "gdrive_capsule:${repo_path}" --max-depth 1 >/dev/null
  if timeout 90 rclone lsf "gdrive_capsule:${repo_path}" --files-only 2>/dev/null | grep -Fxq config; then
    timeout 90 env RESTIC_PASSWORD_FILE="$restic_password_file" \
      restic snapshots --no-lock --repo "rclone:gdrive_capsule:${repo_path}" --compact >/dev/null
  fi
fi
REMOTE
}

resolve_targets

if [[ "${MODE}" == "audit" ]]; then
  for entry in "${TARGET_ENTRIES[@]}"; do
    remote_audit "${entry%%:*}" "${entry##*:}"
  done
  exit 0
fi

if [[ "${MODE}" == "dry-run" ]]; then
  cat <<EOF
DRY RUN: Daisy Restic rclone rollout

Target: ${TARGET}
CT count: ${#TARGET_ENTRIES[@]}
Pinned rclone: v${RCLONE_VERSION}
Archive: ${RCLONE_URL}
SHA-256: ${RCLONE_SHA256}
Secrets: ${SECRETS_FILE}
Pacing: 200ms minimum sleep / burst 1 unless overridden in SOPS
Repository path override: ${RCLONE_PATH_OVERRIDE:-none}
Rollback: restore rclone.conf.pre-daisy-oauth and the previous rclone binary state
EOF
  for entry in "${TARGET_ENTRIES[@]}"; do
    printf '  - %s / %s\n' "${entry%%:*}" "${entry##*:}"
  done
  echo "No SSH connection, secret decryption, download or remote mutation was performed."
  exit 0
fi

if [[ "${MODE}" == "apply" ]]; then
  prepare_artifacts
  for entry in "${TARGET_ENTRIES[@]}"; do
    echo "== Applying ${entry##*:} on ${entry%%:*} =="
    apply_target "${entry%%:*}" "${entry##*:}" "${RCLONE_PATH_OVERRIDE:-${entry##*:}}"
  done
  exit 0
fi

for entry in "${TARGET_ENTRIES[@]}"; do
  echo "== Rolling back ${entry##*:} on ${entry%%:*} =="
  rollback_target "${entry%%:*}" "${entry##*:}" "${RCLONE_PATH_OVERRIDE:-${entry##*:}}"
done

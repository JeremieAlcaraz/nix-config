#!/usr/bin/env bash
# shellcheck disable=SC2029 # Validated values are intentionally expanded before remote pct execution.
set -euo pipefail

export COPYFILE_DISABLE=1

CTID="${ASTER_CTID:-112}"
CROCUS_HOST="${ASTER_CROCUS_HOST:-crocus}"
AGENTS_SRC="${ASTER_AGENTS_SRC:-~/code/agents}"
# Pi vit dans son propre dépôt (~/.pi/agent). Une archive d'agents antérieure à cette
# séparation (certification épinglée) garde un vrai dossier harness/pi : elle est prioritaire.
PI_SRC="${ASTER_PI_SRC:-}"
if [[ -z "${PI_SRC}" ]]; then
  if [[ -d "${AGENTS_SRC}/harness/pi" && ! -L "${AGENTS_SRC}/harness/pi" ]]; then
    PI_SRC="${AGENTS_SRC}/harness/pi"
  else
    PI_SRC="~/.pi/agent"
  fi
fi
AUTH_SOURCE_DIR="${ASTER_AUTH_SOURCE_DIR:-${PI_SRC}}"
REMOTE_RUNTIME_DIR="${ASTER_RUNTIME_DIR:-/srv/pi-worker/runtime/agents}"
REMOTE_AUTH_DIR="${ASTER_AUTH_DIR:-/etc/pi-worker/pi-harness}"
EXCLUDE_FILE="${ASTER_SYNC_EXCLUDE_FILE:-hosts/aster/services/ai-worker/pi-runtime-rsync.exclude}"
DRY_RUN=0

usage() {
  cat <<'EOF'
Usage: hosts/aster/scripts/sync-pi-runtime.sh [--dry-run]

Synchronize the curated pi runtime from marigold ~/.pi/agent and ~/code/agents to aster.

The runtime sync copies only:
  ~/.pi/agent (as harness/pi), and mcp, skills, packages from ~/code/agents

Auth sync is explicit and separate:
  auth.json  -> /etc/pi-worker/pi-harness/auth.json
  mcp-oauth/ -> /etc/pi-worker/pi-harness/mcp-oauth/

Options:
  --dry-run   Build and show what would be synchronized, but do not modify aster.
  -h,--help   Show this help.
EOF
}

log() { printf '[aster-pi-sync] %s\n' "$*"; }
fail() { printf '[aster-pi-sync] ERROR: %s\n' "$*" >&2; exit 1; }

while (($#)); do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    -h|--help) usage; exit 0 ;;
    *) fail "unknown argument: $1" ;;
  esac
  shift
done

[[ -d "${AGENTS_SRC}" ]] || fail "agents source not found: ${AGENTS_SRC}"
[[ -f "${PI_SRC}/settings.json" ]] || fail "missing harness settings: ${PI_SRC}/settings.json"
[[ -f "${EXCLUDE_FILE}" ]] || fail "missing exclude file: ${EXCLUDE_FILE}"
command -v rsync >/dev/null || fail "rsync is required on marigold"
command -v python3 >/dev/null || fail "python3 is required on marigold"
command -v tar >/dev/null || fail "tar is required on marigold"

TOP_LEVELS=(mcp skills packages)
TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "${TMP_DIR}"; }
trap cleanup EXIT

STAGE_DIR="${TMP_DIR}/agents"
mkdir -p "${STAGE_DIR}"

log "staging curated runtime from ${PI_SRC} and ${AGENTS_SRC}"
mkdir -p "${STAGE_DIR}/harness/pi"
rsync -a --delete --exclude-from "${EXCLUDE_FILE}" "${PI_SRC}/" "${STAGE_DIR}/harness/pi/"
for rel in "${TOP_LEVELS[@]}"; do
  if [[ -e "${AGENTS_SRC}/${rel}" ]]; then
    mkdir -p "${STAGE_DIR}/$(dirname "${rel}")"
    rsync -a --delete --exclude-from "${EXCLUDE_FILE}" \
      "${AGENTS_SRC}/${rel}" "${STAGE_DIR}/$(dirname "${rel}")/"
  else
    log "skipping missing ${rel}"
  fi
done

MIMIREMIND_EXTENSION="${STAGE_DIR}/harness/pi/extensions/pi-mimiremind/index.ts"
[[ -f "${MIMIREMIND_EXTENSION}" ]] || fail "curated runtime is missing harness/pi/extensions/pi-mimiremind/index.ts"
[[ "$(find "${STAGE_DIR}/harness/pi/extensions" -path '*mimiremind/index.ts' -type f | wc -l | tr -d ' ')" = 1 ]] \
  || fail "curated runtime must contain MimiRemind exactly once"
[[ ! -e "${STAGE_DIR}/harness/pi/extensions/reminderd" ]] || fail "legacy harness/pi/extensions/reminderd must not be synchronized"
[[ ! -e "${STAGE_DIR}/extensions" ]] || fail "legacy root extensions/ must not be synchronized"

log "rewriting staged harness/pi/settings.json for aster paths"
python3 - "${STAGE_DIR}/harness/pi/settings.json" "${REMOTE_RUNTIME_DIR}" <<'PY'
import json
import sys
from pathlib import Path

settings_path = Path(sys.argv[1])
remote_root = sys.argv[2].rstrip("/")
settings = json.loads(settings_path.read_text())

def rewrite(value):
    if isinstance(value, str):
        for home in ("~", "~"):
            value = value.replace(home + "/.pi/agent", remote_root + "/harness/pi")
            value = value.replace(home + "/.pi/pi-memory", remote_root + "/runtime/pi-memory")
            value = value.replace(home + "/c/agents", remote_root)
        # Exclusions relatives au dossier de Pi : ~/.pi/agent -> <runtime>/harness/pi
        value = value.replace("-../../c/agents/", "-../../")
        return value
    if isinstance(value, list):
        return [rewrite(item) for item in value]
    if isinstance(value, dict):
        return {key: rewrite(item) for key, item in value.items()}
    return value

settings = rewrite(settings)

# Aster est un worker Linux sans écran : retirer ce qui ne fonctionne que sur le Mac.
# pi-vim et pi-better-openai (sharp) ne se chargent pas ici et empêchent Pi de démarrer.
MAC_ONLY = ("codex-computer-use-mcp", "/pi-vim", "/pi-better-openai")
def source(package):
    return package if isinstance(package, str) else package.get("source", "")
settings["packages"] = [
    package for package in settings.get("packages", [])
    if not source(package).startswith("/Users/") and not any(name in source(package) for name in MAC_ONLY)
]
settings.setdefault("extensions", []).append("-extensions/pi-better-openai/index.ts")
# Seul modèle déclaré par configure-worker-clover.py.
settings.update(defaultProvider="clover", defaultModel="gpt-6-luna", enabledModels=["clover/gpt-6-luna"])
settings_path.write_text(json.dumps(settings, indent=2, ensure_ascii=False) + "\n")
PY

log "preserving the Clover provider required by the GitHub stars worker"
python3 "$(dirname "$0")/configure-worker-clover.py" "${STAGE_DIR}/harness/pi/models.json"

log "installing auth symlink placeholders in staged harness"
rm -rf "${STAGE_DIR}/harness/pi/auth.json" "${STAGE_DIR}/harness/pi/mcp-oauth"
ln -s "${REMOTE_AUTH_DIR}/auth.json" "${STAGE_DIR}/harness/pi/auth.json"
ln -s "${REMOTE_AUTH_DIR}/mcp-oauth" "${STAGE_DIR}/harness/pi/mcp-oauth"

if grep -E '(~|~)/(c/agents|\.pi/)|\.\./c/agents' "${STAGE_DIR}/harness/pi/settings.json" >/dev/null; then
  fail "staged settings.json still contains marigold agents or Pi paths"
fi

log "checking staged runtime exclusions"
if find "${STAGE_DIR}" \( -name .git -o -name node_modules -o -name '*.env' -o \( -path "${STAGE_DIR}/harness/pi/sessions/*" ! -type d \) \) | grep -q .; then
  find "${STAGE_DIR}" \( -name .git -o -name node_modules -o -name '*.env' -o \( -path "${STAGE_DIR}/harness/pi/sessions/*" ! -type d \) \) >&2
  fail "staged runtime contains excluded paths"
fi

if [[ "${DRY_RUN}" -eq 1 ]]; then
  log "dry-run: staged runtime summary"
  find "${STAGE_DIR}" -maxdepth 3 -print | sed "s#${STAGE_DIR}#${REMOTE_RUNTIME_DIR}#" | sort | awk 'NR <= 200'
  log "dry-run: MimiRemind extension present exactly once as consumer pi-worker"
  printf '%s\n' "${REMOTE_RUNTIME_DIR}/harness/pi/extensions/pi-mimiremind/index.ts"
  log "dry-run: auth files that would be synchronized"
  [[ -f "${AUTH_SOURCE_DIR}/auth.json" ]] && printf '%s -> %s/auth.json\n' "${AUTH_SOURCE_DIR}/auth.json" "${REMOTE_AUTH_DIR}" || true
  [[ -d "${AUTH_SOURCE_DIR}/mcp-oauth" ]] && printf '%s -> %s/mcp-oauth/\n' "${AUTH_SOURCE_DIR}/mcp-oauth" "${REMOTE_AUTH_DIR}" || true
  log "dry-run complete; aster was not modified"
  exit 0
fi

log "checking Proxmox CT ${CTID} is running"
ssh "${CROCUS_HOST}" "pct status ${CTID} | grep -q 'status: running'"

log "deploying runtime to ${REMOTE_RUNTIME_DIR}"
tar -C "${STAGE_DIR}" -czf - . | ssh "${CROCUS_HOST}" \
  "pct exec ${CTID} -- sh -lc 'set -e; rm -rf \"${REMOTE_RUNTIME_DIR}\"; mkdir -p \"${REMOTE_RUNTIME_DIR}\"; tar -xzf - -C \"${REMOTE_RUNTIME_DIR}\" 2>/dev/null; chown -R root:root \"${REMOTE_RUNTIME_DIR}\"'"

log "installing runtime package dependencies"
ssh "${CROCUS_HOST}" "pct exec ${CTID} -- sh -lc 'set -e
  export PATH=/opt/node-v22.19.0-linux-x64/bin:\$PATH
  for dir in \"${REMOTE_RUNTIME_DIR}\"/packages/* \"${REMOTE_RUNTIME_DIR}\"/harness/pi/packages/* \"${REMOTE_RUNTIME_DIR}\"/harness/pi/extensions/*; do
    test -f \"\$dir/package.json\" || continue
    echo \"== npm deps: \$dir\"
    cd \"\$dir\"
    if test -f package-lock.json; then
      npm ci --omit=dev --omit=optional --ignore-scripts --no-audit --no-fund --legacy-peer-deps >/dev/null
    else
      rm -rf node_modules
      npm install --omit=dev --omit=optional --ignore-scripts --no-audit --no-fund --package-lock=false --legacy-peer-deps >/dev/null
    fi
  done
'"

log "syncing auth material to ${REMOTE_AUTH_DIR}"
ssh "${CROCUS_HOST}" "pct exec ${CTID} -- sh -lc 'set -e; mkdir -p \"${REMOTE_AUTH_DIR}\"; chmod 700 \"${REMOTE_AUTH_DIR}\"; rm -f \"${REMOTE_AUTH_DIR}/auth.json\"; rm -rf \"${REMOTE_AUTH_DIR}/mcp-oauth\"'"
if [[ -f "${AUTH_SOURCE_DIR}/auth.json" ]]; then
  tar -C "${AUTH_SOURCE_DIR}" -czf - auth.json | ssh "${CROCUS_HOST}" \
    "pct exec ${CTID} -- sh -lc 'set -e; tar -xzf - -C \"${REMOTE_AUTH_DIR}\" 2>/dev/null; chown root:root \"${REMOTE_AUTH_DIR}/auth.json\"; chmod 600 \"${REMOTE_AUTH_DIR}/auth.json\"'"
else
  log "auth.json missing locally; leaving remote auth.json absent"
fi
if [[ -d "${AUTH_SOURCE_DIR}/mcp-oauth" ]]; then
  tar -C "${AUTH_SOURCE_DIR}" -czf - mcp-oauth | ssh "${CROCUS_HOST}" \
    "pct exec ${CTID} -- sh -lc 'set -e; tar -xzf - -C \"${REMOTE_AUTH_DIR}\" 2>/dev/null; chown -R root:root \"${REMOTE_AUTH_DIR}/mcp-oauth\"; chmod -R go-rwx \"${REMOTE_AUTH_DIR}/mcp-oauth\"'"
else
  log "mcp-oauth missing locally; leaving remote mcp-oauth absent"
fi
ssh "${CROCUS_HOST}" "pct exec ${CTID} -- sh -lc 'set -e; chmod 700 \"${REMOTE_AUTH_DIR}\"'"

log "validating remote runtime"
ssh "${CROCUS_HOST}" "pct exec ${CTID} -- sh -lc 'set -e
  test -d \"${REMOTE_RUNTIME_DIR}/harness/pi\"
  test -d \"${REMOTE_RUNTIME_DIR}/harness/pi/extensions\"
  test -d \"${REMOTE_RUNTIME_DIR}/harness/pi/packages\"
  test ! -e \"${REMOTE_RUNTIME_DIR}/extensions\"
  test -d \"${REMOTE_RUNTIME_DIR}/mcp\"
  test -d \"${REMOTE_RUNTIME_DIR}/skills\"
  test -d \"${REMOTE_RUNTIME_DIR}/packages\"
  test -d \"${REMOTE_RUNTIME_DIR}/harness/pi/prompts\"
  test -d \"${REMOTE_RUNTIME_DIR}/harness/pi/subagents\"
  test -f \"${REMOTE_RUNTIME_DIR}/harness/pi/extensions/pi-mimiremind/index.ts\"
  test \"\$(find \"${REMOTE_RUNTIME_DIR}/harness/pi/extensions\" -path \"*mimiremind/index.ts\" -type f | wc -l | tr -d \" \")\" = 1
  test ! -e \"${REMOTE_RUNTIME_DIR}/harness/pi/extensions/reminderd\"
  test -L \"${REMOTE_RUNTIME_DIR}/harness/pi/auth.json\"
  test -L \"${REMOTE_RUNTIME_DIR}/harness/pi/mcp-oauth\"
  test -f \"${REMOTE_AUTH_DIR}/auth.json\"
  test \"\$(stat -c %a \"${REMOTE_AUTH_DIR}\")\" = 700
  test \"\$(stat -c %a \"${REMOTE_AUTH_DIR}/auth.json\")\" = 600
  ! grep -R \"~/code/agents\\|~/code/agents\\|~/[.]pi/\\|~/[.]pi/\" \"${REMOTE_RUNTIME_DIR}/harness/pi/settings.json\"
  ! find \"${REMOTE_RUNTIME_DIR}\" \\( -name .git -o -name \"*.env\" -o \\( -path \"${REMOTE_RUNTIME_DIR}/harness/pi/sessions/*\" ! -type d \\) \\) | grep .
'"

log "OK"

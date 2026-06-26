#!/usr/bin/env bash
set -euo pipefail

CTID="${HYACINTH_CTID:-113}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
AGENTS_DIR="${HYACINTH_AGENTS_DIR:-/root/c/agents}"
GITEA_API_URL="${HYACINTH_GITEA_API_URL:-http://host.tailnet.example:3000/api/v1}"
GITEA_OWNER="${HYACINTH_GITEA_OWNER:-jeremiealcaraz}"
GITEA_REPO="${HYACINTH_GITEA_REPO:-agents}"
GITEA_SSH_HOST="${HYACINTH_GITEA_SSH_HOST:host.tailnet.example}"
GITEA_SSH_USER="${HYACINTH_GITEA_SSH_USER:-gitea}"
GITEA_REMOTE_URL="${HYACINTH_GITEA_REMOTE_URL:-${GITEA_SSH_USER}@${GITEA_SSH_HOST}:${GITEA_OWNER}/${GITEA_REPO}.git}"
DEPLOY_KEY_TITLE="${HYACINTH_GITEA_DEPLOY_KEY_TITLE:-hyacinth-hermes-skill-patches}"
REMOTE_KEY_PATH="${HYACINTH_AGENTS_SSH_KEY:-/root/.ssh/hyacinth-hermes-agents-ed25519}"

log() { printf '[hyacinth-agents-git-access] %s\n' "$*"; }
fail() { printf '[hyacinth-agents-git-access] ERROR: %s\n' "$*" >&2; exit 1; }

pct_sh() {
  local script="$1"
  ssh "$PROXMOX_NODE" "pct exec ${CTID} -- bash -lc $(printf '%q' "$script")"
}

get_gitea_token() {
  if [[ -n "${GITEA_TOKEN:-}" ]]; then
    printf '%s' "$GITEA_TOKEN"
    return
  fi
  local cfg="${TEA_CONFIG:-$HOME/.config/tea/config.yml}"
  [[ -f "$cfg" ]] || fail "GITEA_TOKEN is not set and tea config was not found: $cfg"
  python3 - "$cfg" <<'PY'
import re, sys
text = open(sys.argv[1], encoding='utf-8').read()
match = re.search(r"token:\s*'([^']+)'", text)
if not match:
    raise SystemExit('token not found in tea config')
print(match.group(1).strip(), end='')
PY
}

command -v curl >/dev/null || fail "curl is required on marigold"
command -v python3 >/dev/null || fail "python3 is required on marigold"
command -v ssh >/dev/null || fail "ssh is required on marigold"

TOKEN="$(get_gitea_token)"
[[ -n "$TOKEN" ]] || fail "empty Gitea token"

log "checking CT ${CTID} is running"
ssh "$PROXMOX_NODE" "pct status '${CTID}' | grep -q 'status: running'"

log "configuring SSH key and known_hosts on hyacinth"
PUBKEY="$(
pct_sh "set -euo pipefail
  command -v ssh-keygen >/dev/null
  command -v ssh-keyscan >/dev/null
  mkdir -p /root/.ssh
  chmod 700 /root/.ssh
  touch /root/.ssh/known_hosts
  chmod 600 /root/.ssh/known_hosts
  if ! ssh-keygen -F '$GITEA_SSH_HOST' -f /root/.ssh/known_hosts >/dev/null 2>&1; then
    ssh-keyscan -H '$GITEA_SSH_HOST' >> /root/.ssh/known_hosts 2>/dev/null
  fi
  if [ ! -f '$REMOTE_KEY_PATH' ]; then
    ssh-keygen -t ed25519 -N '' -C '$DEPLOY_KEY_TITLE' -f '$REMOTE_KEY_PATH' >/dev/null
  fi
  chmod 600 '$REMOTE_KEY_PATH'
  chmod 644 '$REMOTE_KEY_PATH.pub'
  cat '$REMOTE_KEY_PATH.pub'
"
)"
[[ -n "$PUBKEY" ]] || fail "failed to retrieve public key from hyacinth"

log "ensuring write deploy key exists on ${GITEA_OWNER}/${GITEA_REPO}"
KEYS_JSON="$(curl -fsS -H "Authorization: token $TOKEN" \
  "$GITEA_API_URL/repos/$GITEA_OWNER/$GITEA_REPO/keys")"
KEY_ID="$(printf '%s' "$KEYS_JSON" | python3 -c '
import json, sys
wanted_title, wanted_key = sys.argv[1], sys.argv[2].strip()
keys = json.load(sys.stdin)
for item in keys:
    if (item.get("key") or "").strip() == wanted_key:
        print(item.get("id", ""))
        raise SystemExit
for item in keys:
    if item.get("title") == wanted_title:
        # Title exists but with a different key. Leave it untouched and let the
        # caller create a timestamped title instead of replacing credentials.
        print("")
        raise SystemExit
print("")
' "$DEPLOY_KEY_TITLE" "$PUBKEY")"

if [[ -z "$KEY_ID" ]]; then
  PAYLOAD="$(python3 - "$DEPLOY_KEY_TITLE" "$PUBKEY" <<'PY'
import json, sys
print(json.dumps({"title": sys.argv[1], "key": sys.argv[2].strip(), "read_only": False}))
PY
)"
  curl -fsS -X POST \
    -H "Authorization: token $TOKEN" \
    -H 'Content-Type: application/json' \
    "$GITEA_API_URL/repos/$GITEA_OWNER/$GITEA_REPO/keys" \
    -d "$PAYLOAD" >/dev/null
fi

log "configuring checkout remote and SSH identity"
pct_sh "set -euo pipefail
  test -d '$AGENTS_DIR/.git'
  cat > /root/.ssh/config <<'EOF'
Host $GITEA_SSH_HOST
  HostName $GITEA_SSH_HOST
  User $GITEA_SSH_USER
  IdentityFile $REMOTE_KEY_PATH
  IdentitiesOnly yes
  StrictHostKeyChecking yes
EOF
  chmod 600 /root/.ssh/config
  cd '$AGENTS_DIR'
  git remote set-url origin '$GITEA_REMOTE_URL'
  git fetch --dry-run origin
"

log "OK"

#!/usr/bin/env bash
set -euo pipefail

CTID="${HYACINTH_CTID:-136}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
WORKSPACES_DIR="${HYACINTH_WORKSPACES_DIR:-/root/c/workspaces}"
GITEA_API_URL="${HYACINTH_GITEA_API_URL:-http://host.tailnet.example:3000/api/v1}"
GITEA_OWNER="${HYACINTH_GITEA_OWNER:-jeremiealcaraz}"
GITEA_SSH_HOST="${HYACINTH_GITEA_SSH_HOST:host.tailnet.example}"
GITEA_SSH_USER="${HYACINTH_GITEA_SSH_USER:-gitea}"
GITEA_WORKSPACE_HOST_ALIAS="${HYACINTH_GITEA_WORKSPACE_HOST_ALIAS:host.tailnet.example}"
KEY_TITLE="${HYACINTH_GITEA_WORKSPACES_KEY_TITLE:-hyacinth-hermes-workspaces}"
REMOTE_KEY_PATH="${HYACINTH_WORKSPACES_SSH_KEY:-/root/.ssh/hyacinth-hermes-workspaces-ed25519}"

log() { printf '[hyacinth-workspaces-git-access] %s\n' "$*"; }
fail() { printf '[hyacinth-workspaces-git-access] ERROR: %s\n' "$*" >&2; exit 1; }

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
# Quoted or bare value; anchored so refresh_token never matches.
match = re.search(r"^\s*token:\s*'?([^'\s]+)'?\s*$", text, re.M)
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

log "configuring workspace SSH key and known_hosts on hyacinth"
PUBKEY="$(
pct_sh "set -euo pipefail
  command -v ssh-keygen >/dev/null
  command -v ssh-keyscan >/dev/null
  mkdir -p /root/.ssh '$WORKSPACES_DIR'
  chmod 700 /root/.ssh
  chmod 0755 '$WORKSPACES_DIR'
  touch /root/.ssh/known_hosts
  chmod 600 /root/.ssh/known_hosts
  if ! ssh-keygen -F '$GITEA_SSH_HOST' -f /root/.ssh/known_hosts >/dev/null 2>&1; then
    ssh-keyscan -H '$GITEA_SSH_HOST' >> /root/.ssh/known_hosts 2>/dev/null
  fi
  if [ ! -f '$REMOTE_KEY_PATH' ]; then
    ssh-keygen -t ed25519 -N '' -C '$KEY_TITLE' -f '$REMOTE_KEY_PATH' >/dev/null
  fi
  chmod 600 '$REMOTE_KEY_PATH'
  chmod 644 '$REMOTE_KEY_PATH.pub'
  cat '$REMOTE_KEY_PATH.pub'
"
)"
[[ -n "$PUBKEY" ]] || fail "failed to retrieve public key from hyacinth"

log "ensuring account SSH key exists for ${GITEA_OWNER} workspace repo access"
KEYS_JSON="$(curl -fsS -H "Authorization: token $TOKEN" "$GITEA_API_URL/user/keys")"
KEY_PLAN_JSON="$(printf '%s' "$KEYS_JSON" | python3 -c '
import json, sys
wanted_title, wanted_key = sys.argv[1], sys.argv[2].strip()
keys = json.load(sys.stdin)
ok_id = ""
delete_ids = []
for item in keys:
    key = (item.get("key") or "").strip()
    title = item.get("title")
    item_id = item.get("id")
    if key == wanted_key:
        ok_id = str(item_id)
    elif title == wanted_title:
        delete_ids.append(str(item_id))
print(json.dumps({"ok_id": ok_id, "delete_ids": delete_ids}))
' "$KEY_TITLE" "$PUBKEY")"
KEY_ID="$(python3 -c 'import json, sys; print(json.loads(sys.argv[1])["ok_id"])' "$KEY_PLAN_JSON")"
DELETE_KEY_IDS="$(python3 -c 'import json, sys; print("\n".join(json.loads(sys.argv[1])["delete_ids"]))' "$KEY_PLAN_JSON")"

if [[ -n "$DELETE_KEY_IDS" ]]; then
  log "removing stale account SSH key entries for ${KEY_TITLE}"
  while IFS= read -r delete_key_id; do
    [[ -n "$delete_key_id" ]] || continue
    curl -fsS -X DELETE -H "Authorization: token $TOKEN" "$GITEA_API_URL/user/keys/$delete_key_id" >/dev/null
  done <<<"$DELETE_KEY_IDS"
fi

if [[ -z "$KEY_ID" ]]; then
  PAYLOAD="$(python3 - "$KEY_TITLE" "$PUBKEY" <<'PY'
import json, sys
print(json.dumps({"title": sys.argv[1], "key": sys.argv[2].strip()}))
PY
)"
  curl -fsS -X POST \
    -H "Authorization: token $TOKEN" \
    -H 'Content-Type: application/json' \
    "$GITEA_API_URL/user/keys" \
    -d "$PAYLOAD" >/dev/null
fi

log "configuring workspace SSH host alias"
pct_sh "set -euo pipefail
  touch /root/.ssh/config
  chmod 600 /root/.ssh/config
  python3 - <<'PY'
from pathlib import Path
path = Path('/root/.ssh/config')
text = path.read_text() if path.exists() else ''
lines = text.splitlines()
out = []
i = 0
while i < len(lines):
    if lines[i] == '# BEGIN hyacinth workspaces git access':
        i += 1
        while i < len(lines) and lines[i] != '# END hyacinth workspaces git access':
            i += 1
        i += 1
        continue
    out.append(lines[i])
    i += 1
path.write_text('\n'.join(out).rstrip() + ('\n' if out else ''))
PY
  cat >> /root/.ssh/config <<'EOF'
# BEGIN hyacinth workspaces git access
Host $GITEA_WORKSPACE_HOST_ALIAS
  HostName $GITEA_SSH_HOST
  HostKeyAlias $GITEA_SSH_HOST
  User $GITEA_SSH_USER
  IdentityFile $REMOTE_KEY_PATH
  IdentitiesOnly yes
  StrictHostKeyChecking yes
# END hyacinth workspaces git access
EOF
  chmod 600 /root/.ssh/config
  ssh -o BatchMode=yes -T '$GITEA_SSH_USER@$GITEA_WORKSPACE_HOST_ALIAS' 2>&1 | grep -q 'successfully authenticated'
"

log "OK"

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
KEY_PLAN_JSON="$(printf '%s' "$KEYS_JSON" | python3 -c '
import json, sys
wanted_title, wanted_key = sys.argv[1], sys.argv[2].strip()
keys = json.load(sys.stdin)
ok_id = ""
delete_ids = []
for item in keys:
    key = (item.get("key") or "").strip()
    title = item.get("title")
    read_only = bool(item.get("read_only"))
    item_id = item.get("id")
    if key == wanted_key and not read_only:
        ok_id = str(item_id)
    elif title == wanted_title or key == wanted_key:
        delete_ids.append(str(item_id))
print(json.dumps({"ok_id": ok_id, "delete_ids": delete_ids}))
' "$DEPLOY_KEY_TITLE" "$PUBKEY")"
KEY_ID="$(python3 -c 'import json, sys; print(json.loads(sys.argv[1])["ok_id"])' "$KEY_PLAN_JSON")"
DELETE_KEY_IDS="$(python3 -c 'import json, sys; print("\n".join(json.loads(sys.argv[1])["delete_ids"]))' "$KEY_PLAN_JSON")"

if [[ -n "$DELETE_KEY_IDS" ]]; then
  log "removing stale deploy key entries for ${DEPLOY_KEY_TITLE}"
  while IFS= read -r delete_key_id; do
    [[ -n "$delete_key_id" ]] || continue
    curl -fsS -X DELETE \
      -H "Authorization: token $TOKEN" \
      "$GITEA_API_URL/repos/$GITEA_OWNER/$GITEA_REPO/keys/$delete_key_id" >/dev/null
  done <<<"$DELETE_KEY_IDS"
fi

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
  touch /root/.ssh/config
  chmod 600 /root/.ssh/config
  python3 - <<'PY'
from pathlib import Path

path = Path('/root/.ssh/config')
text = path.read_text()
lines = text.splitlines()
out = []
i = 0
legacy_block = [
    'Host $GITEA_SSH_HOST',
    '  HostName $GITEA_SSH_HOST',
    '  User $GITEA_SSH_USER',
    '  IdentityFile $REMOTE_KEY_PATH',
    '  IdentitiesOnly yes',
    '  StrictHostKeyChecking yes',
]
while i < len(lines):
    if lines[i] == '# BEGIN hyacinth agents git access':
        i += 1
        while i < len(lines) and lines[i] != '# END hyacinth agents git access':
            i += 1
        i += 1
        continue
    if lines[i:i + len(legacy_block)] == legacy_block:
        i += len(legacy_block)
        continue
    out.append(lines[i])
    i += 1
path.write_text('\n'.join(out).rstrip() + ('\n' if out else ''))
PY
  cat >> /root/.ssh/config <<'EOF'
# BEGIN hyacinth agents git access
Host $GITEA_SSH_HOST
  HostName $GITEA_SSH_HOST
  User $GITEA_SSH_USER
  IdentityFile $REMOTE_KEY_PATH
  IdentitiesOnly yes
  StrictHostKeyChecking yes
# END hyacinth agents git access
EOF
  chmod 600 /root/.ssh/config
  cd '$AGENTS_DIR'
  git remote set-url origin '$GITEA_REMOTE_URL'
  git fetch --dry-run origin
"

log "OK"

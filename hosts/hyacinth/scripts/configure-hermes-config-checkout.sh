#!/usr/bin/env bash
# Ensure HERMES_HOME (/root/.hermes) on Hyacinth is the jeremiealcaraz/hermes-config
# checkout (infra#902, #903). Git only tracks an allowlist (SOUL.md, curated skills);
# state, config.yaml and secrets stay ignored. Dedicated write deploy key + SSH alias,
# fetched from Gitea (never from Marigold). Idempotent; never deletes keys and never
# overwrites an existing file: an existing HERMES_HOME (restored from Restic) is
# attached in place and only missing tracked files are checked out.
set -euo pipefail

CTID="${HYACINTH_CTID:-136}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
CHECKOUT_DIR="${HYACINTH_HERMES_CONFIG_DIR:-/root/.hermes}"
GITEA_ORIGIN="${HYACINTH_GITEA_ORIGIN:-https://host.tailnet.example}"
GITEA_OWNER="${HYACINTH_GITEA_OWNER:-jeremiealcaraz}"
GITEA_REPO="${HYACINTH_HERMES_CONFIG_REPO:-hermes-config}"
GITEA_SSH_HOST="${HYACINTH_GITEA_SSH_HOST:host.tailnet.example}"
SSH_ALIAS="${HYACINTH_HERMES_CONFIG_SSH_ALIAS:host.tailnet.example}"
REMOTE_URL="gitea@${SSH_ALIAS}:${GITEA_OWNER}/${GITEA_REPO}.git"
DEPLOY_KEY_TITLE="${HYACINTH_HERMES_CONFIG_KEY_TITLE:-hyacinth-hermes-config}"
REMOTE_KEY_PATH="${HYACINTH_HERMES_CONFIG_SSH_KEY:-/root/.ssh/hyacinth-hermes-config-ed25519}"
GIT_NAME="${HYACINTH_HERMES_CONFIG_GIT_NAME:-Hermes (Hyacinth)}"
GIT_EMAIL="${HYACINTH_HERMES_CONFIG_GIT_EMAIL:-hermes@hyacinth.local}"
TEA_CONFIG="${TEA_CONFIG:-$HOME/.config/tea/config.yml}"

log() { printf '[hyacinth-hermes-config] %s\n' "$*"; }
fail() { printf '[hyacinth-hermes-config] ERROR: %s\n' "$*" >&2; exit 1; }
pct_sh() { ssh "$PROXMOX_NODE" "pct exec ${CTID} -- bash -lc $(printf '%q' "$1")"; }

command -v python3 >/dev/null || fail "python3 is required on marigold"
[[ -f "$TEA_CONFIG" ]] || fail "tea config not found: $TEA_CONFIG"
ssh "$PROXMOX_NODE" "pct status '${CTID}' | grep -q 'status: running'" || fail "CT ${CTID} is not running"

# A fresh CT has no Gitea host key yet: it scans the server and keeps only the keys whose
# fingerprint matches one already trusted by this (operator) machine.
TRUSTED_FPS="$(ssh-keygen -lF "$GITEA_SSH_HOST" 2>/dev/null | awk '!/^#/ {print $3}' | sort -u | tr '\n' ' ')"
[[ "$TRUSTED_FPS" == SHA256:* ]] || fail "no trusted Gitea host key fingerprint on this machine"

log "ensuring SSH key and known_hosts on CT ${CTID}"
PUBKEY="$(pct_sh "set -euo pipefail
  umask 077; mkdir -p /root/.ssh; chmod 700 /root/.ssh; touch /root/.ssh/known_hosts
  if ! ssh-keygen -F '$GITEA_SSH_HOST' -f /root/.ssh/known_hosts >/dev/null 2>&1; then
    scan=\$(mktemp); ssh-keyscan -T 10 '$GITEA_SSH_HOST' 2>/dev/null > \"\$scan\" || true
    added=0
    while IFS= read -r line; do
      case \"\$line\" in '#'*|'') continue ;; esac
      fp=\$(printf '%s\\n' \"\$line\" | ssh-keygen -lf - 2>/dev/null | awk '{print \$2}')
      case ' $TRUSTED_FPS' in *\" \$fp \"*) printf '%s\\n' \"\$line\" >> /root/.ssh/known_hosts; added=1 ;; esac
    done < \"\$scan\"
    rm -f \"\$scan\"
    [ \"\$added\" = 1 ] || { echo 'gitea host key does not match the trusted fingerprint' >&2; exit 1; }
  fi
  [ -f '$REMOTE_KEY_PATH' ] || ssh-keygen -q -t ed25519 -N '' -C '$DEPLOY_KEY_TITLE' -f '$REMOTE_KEY_PATH'
  chmod 600 '$REMOTE_KEY_PATH'; chmod 644 '$REMOTE_KEY_PATH.pub'
  cat '$REMOTE_KEY_PATH.pub'")"
[[ "$PUBKEY" == ssh-ed25519\ * ]] || fail "unexpected public key from hyacinth"

log "ensuring write deploy key ${DEPLOY_KEY_TITLE} on ${GITEA_OWNER}/${GITEA_REPO}"
# Token is read from the tea config inside Python; it never appears in argv.
python3 - "$TEA_CONFIG" "$GITEA_ORIGIN" "$GITEA_OWNER/$GITEA_REPO" "$DEPLOY_KEY_TITLE" "$PUBKEY" <<'PY'
import json, re, sys, urllib.request
cfg, origin, repo, title, pub = sys.argv[1:]
text = open(cfg, encoding="utf-8").read()
blocks = re.split(r"\n\s*-\s+name:", text)
token = None
for b in blocks:
    if re.match(r"\s*Pi-Issues\b", b) and origin in b:
        m = re.search(r"^\s*token:\s*'?([^'\s]+)'?\s*$", b, re.M)
        token = m and m.group(1)
if not token:
    sys.exit("Pi-Issues token for origin not found")
def call(method, path, body=None):
    req = urllib.request.Request(origin + "/api/v1" + path, method=method,
        data=None if body is None else json.dumps(body).encode(),
        headers={"Authorization": "token " + token, "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)
pub = " ".join(pub.split()[:2])
keys = call("GET", f"/repos/{repo}/keys")
same = [k for k in keys if " ".join((k.get("key") or "").split()[:2]) == pub]
if same:
    if any(not k.get("read_only") for k in same):
        print("deploy key already present (write)"); sys.exit(0)
    sys.exit("deploy key present but read-only; fix manually")
if any(k.get("title") == title for k in keys):
    sys.exit("a different deploy key already uses this title; refusing to replace it")
call("POST", f"/repos/{repo}/keys", {"title": title, "key": pub, "read_only": False})
print("deploy key added (write)")
PY

log "ensuring SSH alias and checkout ${CHECKOUT_DIR}"
pct_sh "set -euo pipefail
  touch /root/.ssh/config; chmod 600 /root/.ssh/config
  if ! grep -qx '# BEGIN hyacinth hermes-config git access' /root/.ssh/config; then
    cat >> /root/.ssh/config <<'EOF'
# BEGIN hyacinth hermes-config git access
Host $SSH_ALIAS
  HostName $GITEA_SSH_HOST
  HostKeyAlias $GITEA_SSH_HOST
  User gitea
  IdentityFile $REMOTE_KEY_PATH
  IdentitiesOnly yes
  StrictHostKeyChecking yes
# END hyacinth hermes-config git access
EOF
  fi
  if [ -d '$CHECKOUT_DIR/.git' ]; then
    [ \"\$(git -C '$CHECKOUT_DIR' remote get-url origin)\" = '$REMOTE_URL' ] || { echo 'unexpected origin; refusing' >&2; exit 1; }
    git -C '$CHECKOUT_DIR' fetch -q origin
  elif [ -e '$CHECKOUT_DIR' ]; then
    # Attach an existing HERMES_HOME in place: index from origin/main, worktree untouched.
    git -C '$CHECKOUT_DIR' init -q -b main
    git -C '$CHECKOUT_DIR' remote add origin '$REMOTE_URL'
    git -C '$CHECKOUT_DIR' fetch -q origin main
    git -C '$CHECKOUT_DIR' reset -q origin/main
    git -C '$CHECKOUT_DIR' branch -q -u origin/main
    git -C '$CHECKOUT_DIR' ls-files --deleted -z | xargs -0 -r git -C '$CHECKOUT_DIR' checkout -q --
    echo 'attached existing HERMES_HOME; files differing from Gitea (left untouched):'
    git -C '$CHECKOUT_DIR' status --short
  else
    mkdir -p \"\$(dirname '$CHECKOUT_DIR')\"
    git clone -q '$REMOTE_URL' '$CHECKOUT_DIR'
    chmod 0700 '$CHECKOUT_DIR'
  fi
  git -C '$CHECKOUT_DIR' config user.name '$GIT_NAME'
  git -C '$CHECKOUT_DIR' config user.email '$GIT_EMAIL'
  git -C '$CHECKOUT_DIR' push --dry-run -q origin HEAD:refs/heads/main
  git -C '$CHECKOUT_DIR' status -sb | head -1
  git -C '$CHECKOUT_DIR' log --oneline -1"

log "OK"

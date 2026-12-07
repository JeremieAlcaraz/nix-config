#!/usr/bin/env bash
# Install the Hermes Desktop remote backend (services/hermes-gateway/DESKTOP-BACKEND.md)
# on the Hyacinth CT from Git and 1Password (infra#901):
#   - /etc/hermes-desktop-backend/auth.env (root, 0600) rendered from the 1Password login
#     `hermes-webui` (username, password, signing-key); values only travel through stdin;
#   - the web UI built from the installed Hermes release into
#     /var/lib/hermes-desktop-backend/web-dist (build copy under /var/tmp, never tmpfs /tmp:
#     the 8 November OOM), skipped when web-dist already matches the release;
#   - the systemd unit from Git. The unit is enabled/started only with HYACINTH_START!=0.
# Needs the op-work tmux session. The Tailscale `hermes` service (Serve 443 -> 9119) is
# separate: `just ts-service-add hermes root@hyacinth 9119`, only for the machine named hyacinth.
# shellcheck disable=SC2029 # Validated values are intentionally expanded before remote pct execution.
set -euo pipefail

# 1Password : service account `agents` (Trousseau op-service-account / agents) si présent,
# sinon l'app. Le token n'est passé qu'au processus op (infra#954).
op() {
  local token
  if [[ -z "${OP_SERVICE_ACCOUNT_TOKEN:-}" ]] && token="$(/usr/bin/security find-generic-password -s op-service-account -a agents -w 2>/dev/null)"; then
    OP_SERVICE_ACCOUNT_TOKEN="$token" command op "$@"
  else
    command op "$@"
  fi
}

CTID="${HYACINTH_CTID:-136}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
UNIT="$ROOT/hosts/hyacinth/services/hermes-gateway/systemd/hermes-desktop-backend.service"
OP_ITEM="op://agents/hermes-webui"
START="${HYACINTH_START:-1}"

[[ "$CTID" =~ ^[0-9]+$ ]] || { echo "invalid HYACINTH_CTID" >&2; exit 2; }
[[ -n "${TMUX:-}" ]] || { echo "requires the authenticated 1Password tmux session" >&2; exit 2; }
command -v op >/dev/null || { echo "op is required" >&2; exit 1; }
ct() { ssh -o BatchMode=yes -o ConnectTimeout=10 "$PROXMOX_NODE" "pct exec ${CTID} -- $*"; }
log() { printf '[hyacinth-desktop-backend] %s\n' "$*"; }

log "rendering auth.env from 1Password (values never printed)"
o() { op read --account my.1password.eu "$OP_ITEM/$1"; }
user="$(o username)" password="$(o password)" secret="$(o signing-key)"
[[ -n "$user" && -n "$password" && -n "$secret" ]] || { echo "incomplete 1Password item" >&2; exit 1; }
printf 'HERMES_DASHBOARD_BASIC_AUTH_USERNAME=%s\nHERMES_DASHBOARD_BASIC_AUTH_PASSWORD=%s\nHERMES_DASHBOARD_BASIC_AUTH_SECRET=%s\n' \
  "$user" "$password" "$secret" | ct bash -c "'
set -euo pipefail; umask 077
install -d -m 0700 /etc/hermes-desktop-backend
tmp=\$(mktemp /etc/hermes-desktop-backend/.auth.env.XXXXXX)
cat >\"\$tmp\"
if cmp -s \"\$tmp\" /etc/hermes-desktop-backend/auth.env; then rm -f \"\$tmp\"; echo auth.env unchanged
else chmod 0600 \"\$tmp\"; mv \"\$tmp\" /etc/hermes-desktop-backend/auth.env; echo auth.env written; fi'"
unset user password secret

log "building the web UI of the installed Hermes release when needed"
ct bash -s <<'REMOTE'
set -euo pipefail
RELEASE="$(readlink -f /root/c/hermes-agent)"
DIST=/var/lib/hermes-desktop-backend/web-dist
STAMP=/var/lib/hermes-desktop-backend/web-dist.release
if [ -f "$DIST/index.html" ] && [ "$(cat "$STAMP" 2>/dev/null)" = "$RELEASE" ]; then
  echo "web-dist already built for $(basename "$RELEASE")"; exit 0
fi
if [ -f "$DIST/index.html" ] && [ ! -e "$STAMP" ]; then
  # Hand-built before this script (CT113, 8 November): kept, never rebuilt under a live service.
  echo "existing web-dist without release stamp kept; rebuild explicitly with the upgrade"; exit 0
fi
export PATH=/root/.hermes/node/bin:$PATH
command -v npm >/dev/null || { echo "managed Node missing (install-hermes-node.sh)" >&2; exit 1; }
work="$(mktemp -d /var/tmp/hermes-web-build.XXXXXX)"
trap 'rm -rf "$work"' EXIT
# Isolated copy: never write node_modules into the immutable release tree.
tar -C "$RELEASE" --exclude=./venv --exclude=./node_modules --exclude=./.git -cf - . | tar -C "$work" -xf -
cd "$work"
npm ci --ignore-scripts --no-audit --no-fund >/dev/null
npm run build -w web >/dev/null
[ -f "$work/hermes_cli/web_dist/index.html" ] || { echo "web build produced no index.html" >&2; exit 1; }
install -d -m 0755 /var/lib/hermes-desktop-backend
rm -rf "$DIST.new"
cp -a "$work/hermes_cli/web_dist" "$DIST.new"
rm -rf "$DIST.old"; [ ! -e "$DIST" ] || mv "$DIST" "$DIST.old"
mv "$DIST.new" "$DIST"; rm -rf "$DIST.old"
echo "$RELEASE" >"$STAMP"
echo "web-dist built for $(basename "$RELEASE")"
REMOTE

log "installing the systemd unit from Git"
# install(1) cannot read /dev/stdin through pct exec (unprivileged CT): stage via cat.
ct bash -c "'set -e; t=\$(mktemp); cat >\"\$t\"; install -m 0644 \"\$t\" /etc/systemd/system/hermes-desktop-backend.service; rm -f \"\$t\"; systemctl daemon-reload'" <"$UNIT"
if [ "$START" = "0" ]; then
  ct bash -c "'! systemctl is-enabled --quiet hermes-desktop-backend.service && ! systemctl is-active --quiet hermes-desktop-backend.service'" \
    || { echo "hermes-desktop-backend is enabled or active; refusing with HYACINTH_START=0" >&2; exit 1; }
  log "HYACINTH_START=0: unit installed, neither enabled nor started"
else
  ct systemctl enable --now hermes-desktop-backend.service
  ct bash -c "'for i in \$(seq 30); do code=\$(curl -s -o /dev/null -w %{http_code} http://127.0.0.1:9119/api/config || true); [ \"\$code\" = 401 ] && exit 0; sleep 1; done; exit 1'" \
    || { echo "dashboard did not answer 401 (auth required) on 127.0.0.1:9119" >&2; exit 1; }
  log "active; /api/config requires authentication"
fi

#!/usr/bin/env bash
# Import the shared Google pro identity into /var/lib/hermes-integrations/google-pro of a
# Hyacinth CT (README.md "Authentification et récupération"), from the three 1Password
# objects, through stdin only. Run inside the authenticated op-work tmux session.
# Then checks `gog auth list --check` (read-only) and prints only success/failure.
# HYACINTH_CTID (default 113) / HYACINTH_PROXMOX_NODE (default crocus).
# shellcheck disable=SC2029 # Validated values are intentionally expanded before remote pct execution.
set -euo pipefail
CTID="${HYACINTH_CTID:-113}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
here="$(cd "$(dirname "$0")" && pwd)"
[[ "$CTID" =~ ^[0-9]+$ ]] || { echo "invalid HYACINTH_CTID" >&2; exit 2; }
[[ -n "${TMUX:-}" ]] || { echo "requires the authenticated 1Password tmux session" >&2; exit 2; }
ct() { ssh -o BatchMode=yes -o ConnectTimeout=10 "$PROXMOX_NODE" "pct exec ${CTID} -- $*"; }
A=(--account my.1password.eu)

ct install -d -m 0700 /var/lib/hermes-integrations/google-pro
remote=/root/.cache/infra-gog-import-pro.py
ct bash -c "'umask 077; mkdir -p /root/.cache; cat > $remote'" <"$here/import-pro.py"
work="$(mktemp -d)"; trap 'rm -rf "$work"; ct rm -f "$remote" || true' EXIT
chmod 700 "$work"
op read "${A[@]}" op://Personal/browallia-gogcli-keyring-password/password >"$work/password"
op document get "${A[@]}" --vault Personal browallia-gogcli-pro-recovery >"$work/recovery"
op document get "${A[@]}" --vault Personal browallia-gogcli-pro-oauth-client >"$work/client"
python3 -I - "$work" <<'PY' | ct python3 -I "$remote"
import json, pathlib, sys
w = pathlib.Path(sys.argv[1])
json.dump({'password': (w / 'password').read_text().rstrip('\n'),
           'recovery': json.loads((w / 'recovery').read_text()),
           'client': json.loads((w / 'client').read_text())}, sys.stdout)
PY
ct bash -c "'/usr/local/bin/gog auth list --check --json 2>/dev/null | python3 -I -c \"import json,sys; d=json.load(sys.stdin); a=d.get(\\\"accounts\\\", d) if isinstance(d, dict) else d; ok=any(x.get(\\\"email\\\")==\\\"you@example.com\\\" and x.get(\\\"valid\\\") is True for x in a); print(\\\"auth-check: \\\" + (\\\"valid\\\" if ok else \\\"NOT valid\\\")); sys.exit(0 if ok else 1)\"'"

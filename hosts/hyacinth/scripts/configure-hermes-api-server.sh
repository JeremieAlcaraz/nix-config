#!/usr/bin/env bash
# shellcheck disable=SC2029 # Validated values are intentionally expanded before remote pct execution.
# Loopback Hermes API server (internal Plannotator callbacks) on the Hyacinth runtime .env.
# Writes only the non-secret settings; API_SERVER_KEY comes from 1Password via
# `just hyacinth-env-secrets` and is only checked for presence here (infra#902).
set -euo pipefail

CTID="${HYACINTH_CTID:-113}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
ENV_PATH="${HYACINTH_ENV_PATH:-/root/.local/state/hermes-runtime/.env}"
HOST="${HYACINTH_API_SERVER_HOST:-127.0.0.1}"
PORT="${HYACINTH_API_SERVER_PORT:-8642}"

log() { printf '[hyacinth-api-server] %s\n' "$*"; }
fail() { printf '[hyacinth-api-server] ERROR: %s\n' "$*" >&2; exit 1; }

[[ "$HOST" =~ ^[0-9.]+$ && "$PORT" =~ ^[0-9]+$ ]] || fail "invalid host/port"

log "ensuring loopback API server settings in ${ENV_PATH}"
ssh "$PROXMOX_NODE" "pct exec ${CTID} -- python3 -I - '$ENV_PATH' '$HOST' '$PORT'" <<'PY'
import os, sys
path, host, port = sys.argv[1:4]
if not os.path.isfile(path):
    sys.exit("missing runtime .env; restore HERMES_HOME from Restic first")
want = {"API_SERVER_ENABLED": "true", "API_SERVER_HOST": host, "API_SERVER_PORT": port}
lines = open(path).read().splitlines()
out, seen, changed = [], set(), []
for line in lines:
    key = line.split("=", 1)[0]
    if key in want:
        seen.add(key)
        if line != "%s=%s" % (key, want[key]):
            changed.append(key)
        out.append("%s=%s" % (key, want[key]))
    else:
        out.append(line)
for key in want:
    if key not in seen:
        changed.append(key); out.append("%s=%s" % (key, want[key]))
key_ok = any(l.startswith("API_SERVER_KEY=") and len(l.split("=", 1)[1]) >= 32 for l in out)
if changed:
    tmp = path + ".tmp-api-server"
    with open(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
        f.write("\n".join(out) + "\n")
    os.replace(tmp, path)
print("changed: %s" % (", ".join(sorted(changed)) or "none"))
if not key_ok:
    sys.exit("API_SERVER_KEY missing; run `just hyacinth-env-secrets apply` (1Password)")
PY
log "OK"

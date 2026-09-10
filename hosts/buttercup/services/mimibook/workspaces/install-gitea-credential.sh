#!/usr/bin/env bash
set -euo pipefail

CONFIRMATION="${1:-}"
[[ "$CONFIRMATION" == buttercup ]] || { echo "exact confirmation required: buttercup" >&2; exit 2; }
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
SECRETS_FILE="${BUTTERCUP_SECRETS_FILE:-$ROOT/hosts/buttercup/secrets/buttercup.yaml}"
REMOTE_HOST="${BUTTERCUP_TAILSCALE_TARGET:-root@buttercup}"
command -v sops >/dev/null 2>&1 || { echo "sops is required" >&2; exit 127; }
[[ -f "$SECRETS_FILE" ]] || { echo "missing encrypted Buttercup secrets file" >&2; exit 1; }

# shellcheck disable=SC2016 # The quoted program expands only on Buttercup.
sops --decrypt --output-type json "$SECRETS_FILE" \
  | python3 -c '
import json,sys
p=json.load(sys.stdin).get("mimibook_workspaces", {})
username=p.get("gitea_username", "")
token=p.get("gitea_token", "")
if not username or not token or "FILL_WITH_SOPS" in (username, token):
    raise SystemExit("encrypted Mimibook workspace credential is incomplete")
if any(c in username + token for c in "\r\n\0"):
    raise SystemExit("Mimibook workspace credential contains forbidden characters")
print(f"GITEA_USERNAME={username}")
print(f"GITEA_TOKEN={token}")
' \
  | tailscale ssh "$REMOTE_HOST" '
      set -euo pipefail
      install -d -m 0750 -o root -g mimibook-workspaces /etc/mimibook
      temporary=$(mktemp /etc/mimibook/.workspace-gitea.env.XXXXXX)
      trap "rm -f \"$temporary\"" EXIT
      cat > "$temporary"
      chown root:root "$temporary"
      chmod 0600 "$temporary"
      mv -f "$temporary" /etc/mimibook/workspace-gitea.env
      systemctl restart mimibook-workspace-controller.service
      ready=0
      for _ in $(seq 1 30); do
        if runuser -u mimibook -- python3 /opt/infra/mimibook/workspaces/controller.py \
            --config /etc/mimibook/workspaces.json request --json "{\"operation\":\"health\"}" >/dev/null 2>&1; then
          ready=1
          break
        fi
        sleep 1
      done
      [[ "$ready" == 1 ]] || { echo "workspace controller socket did not become ready" >&2; exit 1; }
      runuser -u mimibook -- python3 /opt/infra/mimibook/workspaces/controller.py \
        --config /etc/mimibook/workspaces.json request --json "{\"operation\":\"refresh\"}" >/dev/null
      /opt/infra/mimibook/workspaces/check-controller.sh
    '

echo "Mimibook Gitea credential installed from SOPS and authenticated refresh passed without printing its value."

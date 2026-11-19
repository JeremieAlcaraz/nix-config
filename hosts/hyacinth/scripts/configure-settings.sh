#!/usr/bin/env bash
# Réglages Hermes hors modèles (hermes-settings.yaml) : dry-run, puis apply <empreinte>.
# Écrit uniquement ~/.hermes/config.yaml sur Hyacinth ; ni .env, ni Marigold, ni restart.
set -euo pipefail
[[ "${HYACINTH_CTID:-136}" =~ ^[0-9]+$ ]] || { echo "invalid HYACINTH_CTID" >&2; exit 2; }
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DECLARATION="$HERE/../services/hermes-gateway/hermes-settings.yaml"
CONFIG=$(awk '/^config_path:/ {print $2}' "$DECLARATION")
[[ "$CONFIG" == /root/.hermes/config.yaml ]] || { echo "unexpected config_path: $CONFIG" >&2; exit 2; }
B64=$(base64 < "$DECLARATION" | tr -d '\n')
case "${1:-dry-run}" in
  dry-run) [[ $# -le 1 ]] || exit 2; ARGS='' ;;
  apply)
    [[ $# -eq 2 && "$2" =~ ^[a-f0-9]{64}$ ]] || { echo 'Usage: configure-settings.sh apply <fingerprint>' >&2; exit 2; }
    ARGS=" --apply $2" ;;
  *) echo 'Usage: configure-settings.sh [dry-run|apply <fingerprint>]' >&2; exit 2 ;;
esac
ssh -o BatchMode=yes -o ConnectTimeout=10 crocus \
  "pct exec ${HYACINTH_CTID:-136} -- /root/c/hermes-agent/venv/bin/python -I - --config $CONFIG --declaration-b64 $B64$ARGS" \
  < "$HERE/configure-settings.py"

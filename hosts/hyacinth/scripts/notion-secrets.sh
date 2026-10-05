#!/usr/bin/env bash
# Notion-only convergence: never restart, update Hermes, or print credentials.
set -euo pipefail
set +x
umask 077
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
MODE="${1:-dry-run}"
MANIFEST="${HYACINTH_NOTION_SECRETS_FILE:-$ROOT/hosts/hyacinth/services/hermes-gateway/secrets/hermes-gateway.yaml}"
OPERATOR=/root/.local/state/hermes-notion-844/operator/notion-runtime.py
case "$MODE" in
  dry-run)
    echo 'Hyacinth CT113: converge NOTION_API_KEY/NOTION_API_TOKEN only, atomic 0600; preserve foreign keys.'
    echo 'DRY RUN: no SSH, decryption, secret transfer or restart.'
    exit 0 ;;
  check) ;;
  apply) [[ "${2:-}" == hyacinth ]] || { echo 'apply requires explicit target: apply hyacinth' >&2; exit 2; } ;;
  *) echo 'usage: notion-secrets.sh [dry-run|check|apply hyacinth]' >&2; exit 2 ;;
esac
if [[ "$MODE" == check ]]; then
  ssh -o BatchMode=yes -o ConnectTimeout=10 crocus \
    'pct exec 113 -- /root/c/hermes-agent/venv/bin/python - check' <"$ROOT/hosts/hyacinth/scripts/notion-runtime.py"
  exit 0
fi
if [[ "$MODE" == apply ]]; then
  PRIVATE="$(mktemp -d)"
  trap 'rm -rf "$PRIVATE"' EXIT
  chmod 0700 "$PRIVATE"
  sops --decrypt --extract '["notion"]["api_token"]' "$MANIFEST" >"$PRIVATE/token" 2>"$PRIVATE/error" || { echo 'SOPS token unavailable; nothing deployed' >&2; exit 1; }
  python3 - "$PRIVATE/token" "$PRIVATE/payload" "$ROOT" <<'PY'
import importlib.util,json,os,sys
from pathlib import Path
spec=importlib.util.spec_from_file_location('worker',Path(sys.argv[3])/'hosts/hyacinth/scripts/notion-runtime.py')
m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
try:
    token=m.validate(Path(sys.argv[1]).read_text().strip())
    Path(sys.argv[2]).write_text(json.dumps({'token':token}));os.chmod(sys.argv[2],0o600)
except Exception:
    print('Invalid Notion credential; no deployment',file=sys.stderr);sys.exit(1)
PY
fi
# Stage only the non-secret worker, outside the active source/runtime.
# shellcheck disable=SC2016 # Variables belong to the remote shell, not this process.
STAGE='umask 077; mkdir -p /root/.local/state/hermes-notion-844/operator; tmp=$(mktemp /root/.local/state/hermes-notion-844/operator/.worker.XXXXXX); trap '\''rm -f "$tmp"'\'' EXIT; cat >"$tmp"; chmod 0700 "$tmp"; mv "$tmp" /root/.local/state/hermes-notion-844/operator/notion-runtime.py'
# shellcheck disable=SC2029 # Constant non-secret script, quoted for the remote shell.
ssh -o BatchMode=yes -o ConnectTimeout=10 crocus \
  "pct exec 113 -- bash -c $(printf '%q' "$STAGE")" \
  <"$ROOT/hosts/hyacinth/scripts/notion-runtime.py"
if [[ "$MODE" == apply ]]; then
  ssh -o BatchMode=yes -o ConnectTimeout=10 crocus \
    "pct exec 113 -- /root/c/hermes-agent/venv/bin/python $OPERATOR apply" <"$PRIVATE/payload"
else
  ssh -o BatchMode=yes -o ConnectTimeout=10 crocus \
    "pct exec 113 -- /root/c/hermes-agent/venv/bin/python $OPERATOR check"
fi

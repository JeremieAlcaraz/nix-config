#!/usr/bin/env bash
# #847 : activation audio OpenAI, source de vérité 1Password, aucun restart.
set -euo pipefail
set +x
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo 'Usage: configure-stt-openai.sh [dry-run|apply]' >&2; exit 2 ;; esac
CODE=$(python3 - "$HERE/configure-stt-openai.py" <<'PY'
import base64,sys
from pathlib import Path
print(base64.b64encode(Path(sys.argv[1]).read_bytes()).decode())
PY
)
REMOTE="pct exec 113 -- /root/c/hermes-agent/venv/bin/python -c \"import base64; exec(compile(base64.b64decode('$CODE'), '<infra-stt-openai>', 'exec'))\""
if [[ "$MODE" == apply ]]; then
  [[ -n "${TMUX:-}" ]] || { echo 'Apply requires the dedicated authenticated 1Password tmux session' >&2; exit 2; }
  op read --account my.1password.eu 'op://Personal/Hyacinth OpenAI STT/credential' |
    ssh -o BatchMode=yes -o ConnectTimeout=10 crocus "$REMOTE --apply"
else
  ssh -o BatchMode=yes -o ConnectTimeout=10 crocus "$REMOTE"
fi

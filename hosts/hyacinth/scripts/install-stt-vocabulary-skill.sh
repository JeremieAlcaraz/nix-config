#!/usr/bin/env bash
# #851: code bundle only; no dictionary/master, activation or service restart.
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ACTION=${1:?Usage: bundle <output> | check/probe <bundle> | install <bundle> <context-sha> <INSTALL-SKILL:bundle:context>}
case "$ACTION" in
 bundle)
  [[ $# == 2 ]] || exit 2
  exec python3 "$HERE/install-stt-vocabulary-skill.py" bundle --agents "${STT_SKILL_AGENTS_SOURCE:-$HOME/c/hermes-config}" --destination "$2"
  ;;
 check|probe) [[ $# == 2 ]] || exit 2; ARGS=("$ACTION") ;;
 install) [[ $# == 4 ]] || exit 2; ARGS=(install --context "$3" --confirm "$4") ;;
 *) echo 'Unsupported action' >&2;exit 2 ;;
esac
BUNDLE=$2
[[ -f "$BUNDLE" && ! -L "$BUNDLE" ]] || { echo 'Regular code bundle required' >&2;exit 2; }
CODE=$(python3 - "$HERE/install-stt-vocabulary-skill.py" <<'PY'
import base64,sys
from pathlib import Path
print(base64.b64encode(Path(sys.argv[1]).read_bytes()).decode())
PY
)
QUOTED=$(python3 - "${ARGS[@]}" <<'PY'
import shlex,sys
print(' '.join(shlex.quote(x) for x in sys.argv[1:]))
PY
)
REMOTE="pct exec 113 -- /usr/bin/python3 -I -B -c \"import base64; exec(compile(base64.b64decode('$CODE'), '<infra-stt-skill>', 'exec'))\" $QUOTED"
ssh -o BatchMode=yes -o ConnectTimeout=10 crocus "$REMOTE" < "$BUNDLE"

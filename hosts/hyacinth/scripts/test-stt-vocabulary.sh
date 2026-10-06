#!/usr/bin/env bash
# A/B ponctuel #850 ; plan gratuit par défaut, run nécessite SHA du plan revu.
set -euo pipefail
set +x
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[[ $# == 2 || $# == 3 ]] || { echo 'plan|run <release-sha> [WHISPER-AB:<plan-sha>]' >&2; exit 2; }
ACTION="$1"; RELEASE="$2"
[[ "$RELEASE" =~ ^[0-9a-f]{64}$ ]] || exit 2
ARGS=("$ACTION" --release-id "$RELEASE")
case "$ACTION" in
 plan) [[ $# == 2 ]] || exit 2 ;;
 run|review) [[ $# == 3 && "$3" =~ ^WHISPER-AB:[0-9a-f]{64}$ ]] || exit 2; ARGS+=(--confirm "$3") ;;
 *) exit 2 ;;
esac
CODE=$(python3 - "$HERE" <<'PY'
import base64,sys
from pathlib import Path
root=Path(sys.argv[1])
control=base64.b64encode((root/'configure-stt-vocabulary.py').read_bytes()).decode()
test=base64.b64encode((root/'test-stt-vocabulary.py').read_bytes()).decode()
program=f"import base64,types; ns={{'__name__':'stt_control'}}; exec(compile(base64.b64decode('{control}'),'<stt-control>','exec'),ns); CONTROL=types.SimpleNamespace(**ns); exec(compile(base64.b64decode('{test}'),'<stt-ab>','exec'))"
print(base64.b64encode(program.encode()).decode())
PY
)
printf -v QUOTED ' %q' "${ARGS[@]}"
ssh -o BatchMode=yes -o ConnectTimeout=10 crocus "pct exec 113 -- /root/c/hermes-agent/venv/bin/python -I -B -c \"import base64; exec(compile(base64.b64decode('$CODE'), '<infra-stt-ab>', 'exec'))\"$QUOTED" < /dev/null

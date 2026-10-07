#!/usr/bin/env bash
# #850. Check readonly par défaut. Aucune commande de restart/Git/auth/secret.
set -euo pipefail
set +x
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACTION="${1:-check}"
shift "$(( $# > 0 ? 1 : 0 ))"
ARGS=("$ACTION")
BUNDLE=""
case "$ACTION" in
 check|status) [[ $# == 0 ]] || { echo 'check takes no arguments' >&2; exit 2; } ;;
 pause-propose)
  [[ $# == 1 && "$1" =~ ^[0-9a-f]{64}$ ]] || exit 2
  ARGS+=(--release-id "$1") ;;
 pause-apply)
  [[ $# == 4 && "$1" =~ ^[0-9a-f]{24}$ && "$2" =~ ^[0-9a-f]{64}$ && "$3" =~ ^[0-9a-f]{64}$ && "$4" == "PAUSE:$1:$2:$3" ]] || exit 2
  ARGS+=(--proposal-id "$1" --release-id "$2" --config-sha "$3" --confirm "$4") ;;
 probe)
  [[ $# == 1 && "$1" =~ ^[0-9a-f]{64}$ ]] || { echo 'probe <reviewed-release-id>' >&2; exit 2; }
  ARGS+=(--release-id "$1") ;;
 initialize)
  [[ $# == 5 ]] || { echo 'initialize <proposal.json> <proposal-id> <release-sha> <config-sha> <INIT:id:release:config>' >&2; exit 2; }
  BUNDLE="$1"
  [[ -f "$BUNDLE" && ! -L "$BUNDLE" && "$2" =~ ^[0-9a-f]{24}$ && "$3" =~ ^[0-9a-f]{64}$ && "$4" =~ ^[0-9a-f]{64}$ && "$5" == "INIT:$2:$3:$4" ]] || { echo 'exact reviewed initialization required' >&2; exit 2; }
  ARGS+=(--proposal-id "$2" --release-id "$3" --config-sha "$4" --confirm "$5") ;;
 install)
  [[ $# == 4 || ( $# == 5 && "$5" == --recover-incomplete ) ]] || { echo 'install <bundle.tar> <bundle-sha> <config-sha> <exact-confirmation> [--recover-incomplete]' >&2; exit 2; }
  PREFIX=INSTALL
  [[ $# != 5 ]] || { PREFIX=INSTALL-RECOVER; ARGS+=(--recover-incomplete); }
  BUNDLE="$1"
  [[ -f "$BUNDLE" && ! -L "$BUNDLE" ]] || { echo 'regular reviewed bundle required' >&2; exit 2; }
  [[ "$2" =~ ^[0-9a-f]{64}$ && "$3" =~ ^[0-9a-f]{64}$ && "$4" == "$PREFIX:$2:$3" ]] || { echo 'exact reviewed digests/confirmation required' >&2; exit 2; }
  ARGS+=(--bundle-sha "$2" --config-sha "$3" --confirm "$4") ;;
 enable|rollback)
  [[ $# == 3 ]] || { echo "$ACTION <release-id> <config-sha> <exact-confirmation>" >&2; exit 2; }
  [[ "$1" =~ ^[0-9a-f]{64}$ && "$2" =~ ^[0-9a-f]{64}$ ]] || { echo 'reviewed digests required' >&2; exit 2; }
  PREFIX=ENABLE; [[ "$ACTION" != rollback ]] || PREFIX=ROLLBACK
  [[ "$3" == "$PREFIX:$1:$2" ]] || { echo 'exact confirmation required' >&2; exit 2; }
  ARGS+=(--release-id "$1" --config-sha "$2" --confirm "$3") ;;
 *) echo 'Usage: configure-stt-vocabulary.sh [check|status|probe|initialize|install|enable|rollback] ...' >&2; exit 2 ;;
esac
CODE=$(python3 - "$HERE/configure-stt-vocabulary.py" <<'PY'
import base64,sys
from pathlib import Path
print(base64.b64encode(Path(sys.argv[1]).read_bytes()).decode())
PY
)
printf -v QUOTED ' %q' "${ARGS[@]}"
REMOTE="pct exec 113 -- /root/c/hermes-agent/venv/bin/python -I -B -c \"import base64; exec(compile(base64.b64decode('$CODE'), '<infra-stt-vocabulary>', 'exec'))\"$QUOTED"
if [[ "$ACTION" == install || "$ACTION" == initialize ]]; then
 ssh -o BatchMode=yes -o ConnectTimeout=10 crocus "$REMOTE" < "$BUNDLE"
else
 ssh -o BatchMode=yes -o ConnectTimeout=10 crocus "$REMOTE" < /dev/null
fi

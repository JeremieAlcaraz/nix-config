#!/usr/bin/env bash
# Stage reviewed operator code outside live runtime/source; activation has no default.
set -euo pipefail
umask 077
export COPYFILE_DISABLE=1
SHA=83eef741bd07d5d39d5d5ecb4b9bba022c9544fb
MODE="${1:-}"
[[ "$MODE" == --inspect || ( ( "$MODE" == --activate || "$MODE" == --rollback ) && "$#" == 3 && "$2" == "$SHA" && "$3" =~ ^[0-9]+$ ) ]] || {
  echo 'Usage: stage-cutover.sh --inspect | --activate|--rollback <approved-sha> <approved-current-pid>' >&2
  exit 2
}
OPERATOR=/root/.local/state/hermes-upgrade-842/operator
ssh -o BatchMode=yes -o ConnectTimeout=10 crocus "pct exec 113 -- mkdir -p -m 700 '$OPERATOR'"
tar --no-xattrs -C hosts/hyacinth/scripts -cf - cutover-upgrade.py exchange-upgrade-paths.py | \
  ssh -o BatchMode=yes -o ConnectTimeout=10 crocus "pct exec 113 -- tar -xf - -C '$OPERATOR'"
if [[ "$MODE" == --inspect ]]; then
  ssh -o BatchMode=yes -o ConnectTimeout=10 crocus "pct exec 113 -- /root/c/hermes-agent/venv/bin/python '$OPERATOR/cutover-upgrade.py' --inspect"
else
  # Invoke only after separate reviewed production approval and Telegram interruption warning.
  ssh -o BatchMode=yes -o ConnectTimeout=10 crocus \
    "pct exec 113 -- /root/c/hermes-agent/venv/bin/python '$OPERATOR/cutover-upgrade.py' '$MODE' '$SHA' --expect-pid '$3'"
fi

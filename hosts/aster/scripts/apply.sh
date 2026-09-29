#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;; esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
CTID="${ASTER_CTID:-112}"
CROCUS_HOST="${ASTER_CROCUS_HOST:-crocus}"
AUTH_SOURCE_DIR="${ASTER_AUTH_SOURCE_DIR:-~/code/agents/harness/pi}"
MODEL_HELPER="$ROOT/hosts/aster/scripts/aster-model-catalog.py"

if [[ "$MODE" == dry-run ]]; then
  cat <<EOF
DRY RUN: converge Aster Pi worker CT ${CTID} on ${CROCUS_HOST}
  1. install Debian worker prerequisites
  2. build and install the pinned local Pi release
  3. sync the curated agents runtime
  4. source auth only from: ${AUTH_SOURCE_DIR}
  5. create /srv/pi-worker/runs with mode 0700
  6. install the Aster model catalog helper
  7. run the canonical read-only Aster check
No SSH, package, Pi, runtime, auth or service mutation was performed.
EOF
  exit 0
fi

ASTER_CTID="$CTID" ASTER_CROCUS_HOST="$CROCUS_HOST" "$ROOT/hosts/aster/scripts/bootstrap-prereqs.sh"
ASTER_CTID="$CTID" ASTER_CROCUS_HOST="$CROCUS_HOST" "$ROOT/hosts/aster/scripts/install-pi-release.sh"
ASTER_CTID="$CTID" ASTER_CROCUS_HOST="$CROCUS_HOST" ASTER_AUTH_SOURCE_DIR="$AUTH_SOURCE_DIR" "$ROOT/hosts/aster/scripts/sync-pi-runtime.sh"
ssh "$CROCUS_HOST" "pct exec '$CTID' -- sh -lc 'set -eu; mkdir -p /srv/pi-worker/runs /usr/local/libexec; chmod 700 /srv/pi-worker/runs'"
ssh "$CROCUS_HOST" "pct exec '$CTID' -- sh -lc 'umask 022; cat >/usr/local/libexec/aster-model-catalog; chmod 0755 /usr/local/libexec/aster-model-catalog'" <"$MODEL_HELPER"
ASTER_CTID="$CTID" ASTER_CROCUS_HOST="$CROCUS_HOST" "$ROOT/hosts/aster/scripts/check.sh"

printf 'Aster Pi worker convergence complete for CT %s on %s\n' "$CTID" "$CROCUS_HOST"

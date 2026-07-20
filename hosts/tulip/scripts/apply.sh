#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;; esac
if [[ "$MODE" == "apply" ]]; then
  echo "Refusing apply: runner registration and secret handoff require a dedicated reviewed operation." >&2
  exit 1
fi
cat <<'EOF'
DRY RUN: Tulip runner files remain under services/gitea-large-runner.
No SSH, registration, service, secret or runtime mutation was performed.
EOF

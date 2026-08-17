#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
[[ "$MODE" == dry-run || "$MODE" == apply ]] || { echo "usage: $0 [dry-run|apply]" >&2; exit 2; }
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

"$ROOT/bootstrap.sh" "$MODE"

if [[ "$MODE" == dry-run ]]; then
  "$ROOT/install-launchd.sh" dry-run
  cat <<'EOF'
DRY RUN: no Mutagen binary, LaunchAgent, session, remote marker or mirror content was changed.
Apply installs the pinned local Mutagen runtime, synchronously creates/resumes the one-way replica, then registers the retrying LaunchAgent.
EOF
  exit 0
fi

# Establish the session before launchd can invoke the same idempotent ensure path.
# This avoids concurrent first-time session creation during LaunchAgent bootstrap.
"$ROOT/content-dev-sync.sh" start
"$ROOT/install-launchd.sh" apply
"$ROOT/check.sh"

#!/usr/bin/env bash
set -euo pipefail

[[ $# -gt 0 ]] || { echo "Usage: run-locked.sh COMMAND [ARG ...]" >&2; exit 2; }
FLOCK_BIN="${ANDROID_BUILDER_FLOCK_BIN:-flock}"
LOCK_FILE="${ANDROID_BUILDER_LOCK_FILE:-/run/lock/android-builder.lock}"
CAPACITY_EXIT_CODE="${ANDROID_BUILDER_CAPACITY_EXIT_CODE:-75}"
[[ "$CAPACITY_EXIT_CODE" =~ ^[0-9]+$ ]] || { echo "invalid capacity exit code" >&2; exit 2; }
install -d -m 0755 "$(dirname "$LOCK_FILE")"

set +e
"$FLOCK_BIN" --close --nonblock --conflict-exit-code "$CAPACITY_EXIT_CODE" "$LOCK_FILE" "$@"
code=$?
set -e
if [[ "$code" -eq "$CAPACITY_EXIT_CODE" ]]; then
  printf '[android-builder] capacity busy: another build holds %s\n' "$LOCK_FILE" >&2
fi
exit "$code"

#!/usr/bin/env bash
set -euo pipefail

JOB_ID="${1:-}"
JOB_DIR="${ANDROID_BUILDER_JOB_DIR:-/run/android-builder/jobs}"
TERM_GRACE_SECONDS="${ANDROID_BUILDER_TERM_GRACE_SECONDS:-5}"
[[ "$JOB_ID" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "Usage: cancel-build.sh BUILD_ID" >&2; exit 2; }
[[ "$TERM_GRACE_SECONDS" =~ ^[0-9]+$ ]] || { echo "invalid termination grace" >&2; exit 2; }
pid_file="$JOB_DIR/$JOB_ID.pid"
if [[ ! -s "$pid_file" ]]; then
  printf '[android-builder] no active job for %s\n' "$JOB_ID"
  exit 0
fi
pid="$(cat "$pid_file")"
[[ "$pid" =~ ^[0-9]+$ ]] || { echo "invalid job pid for $JOB_ID" >&2; exit 1; }

printf '[android-builder] cancelling job %s process group %s\n' "$JOB_ID" "$pid"
kill -TERM -- "-$pid" 2>/dev/null || true
deadline=$((SECONDS + TERM_GRACE_SECONDS))
while kill -0 "$pid" 2>/dev/null && [[ "$SECONDS" -lt "$deadline" ]]; do
  sleep 0.1
done
if kill -0 "$pid" 2>/dev/null; then
  printf '[android-builder] force-killing job %s process group %s\n' "$JOB_ID" "$pid" >&2
  kill -KILL -- "-$pid" 2>/dev/null || true
fi
rm -f "$pid_file"

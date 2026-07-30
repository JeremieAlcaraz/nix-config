#!/usr/bin/env bash
set -euo pipefail

[[ $# -gt 0 ]] || { echo "Usage: run-managed.sh COMMAND [ARG ...]" >&2; exit 2; }
SETSID_BIN="${ANDROID_BUILDER_SETSID_BIN:-setsid}"
TERM_GRACE_SECONDS="${ANDROID_BUILDER_TERM_GRACE_SECONDS:-10}"
JOB_ID="${ANDROID_BUILDER_JOB_ID:-}"
JOB_DIR="${ANDROID_BUILDER_JOB_DIR:-/run/android-builder/jobs}"
[[ "$TERM_GRACE_SECONDS" =~ ^[0-9]+$ ]] || { echo "invalid termination grace: $TERM_GRACE_SECONDS" >&2; exit 2; }
[[ -z "$JOB_ID" || "$JOB_ID" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "invalid Android builder job id" >&2; exit 2; }
pid_file=""
if [[ -n "$JOB_ID" ]]; then
  install -d -m 0755 "$JOB_DIR"
  pid_file="$JOB_DIR/$JOB_ID.pid"
fi

child_pid=""
cleanup_pid_file() {
  [[ -z "$pid_file" ]] || rm -f "$pid_file"
}
trap cleanup_pid_file EXIT
terminate_group() {
  local code="$1"
  trap - HUP INT TERM
  if [[ -n "$child_pid" ]] && kill -0 "$child_pid" 2>/dev/null; then
    printf '[android-builder] terminating process group %s\n' "$child_pid" >&2
    kill -TERM -- "-$child_pid" 2>/dev/null || true
    local deadline=$((SECONDS + TERM_GRACE_SECONDS))
    while kill -0 "$child_pid" 2>/dev/null && [[ "$SECONDS" -lt "$deadline" ]]; do
      sleep 0.1
    done
    if kill -0 "$child_pid" 2>/dev/null; then
      printf '[android-builder] force-killing process group %s\n' "$child_pid" >&2
      kill -KILL -- "-$child_pid" 2>/dev/null || true
    fi
    wait "$child_pid" 2>/dev/null || true
  fi
  exit "$code"
}
trap 'terminate_group 129' HUP
trap 'terminate_group 130' INT
trap 'terminate_group 143' TERM

"$SETSID_BIN" "$@" &
child_pid=$!
if [[ -n "$pid_file" ]]; then
  printf '%s\n' "$child_pid" > "$pid_file.tmp"
  mv "$pid_file.tmp" "$pid_file"
fi
set +e
wait "$child_pid"
code=$?
set -e
child_pid=""
exit "$code"

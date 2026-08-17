#!/usr/bin/env bash
set -euo pipefail
export COPYFILE_DISABLE=1

usage() {
  cat >&2 <<'EOF'
Usage: build.sh [OPTIONS] SOURCE_DIR [PROFILE]

Options:
  --artifact-mode none|pull  Build only or retrieve artifacts (default: pull)
  --destination PATH        Absolute artifact destination (pull mode only)
  --build-id ID             Stable identifier for this build attempt
  --result-json PATH        Write the structured result atomically to PATH
EOF
  exit 2
}

ARTIFACT_MODE="pull"
DESTINATION=""
BUILD_ID=""
RESULT_JSON=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --artifact-mode) ARTIFACT_MODE="${2:-}"; shift 2 ;;
    --destination) DESTINATION="${2:-}"; shift 2 ;;
    --build-id) BUILD_ID="${2:-}"; shift 2 ;;
    --result-json) RESULT_JSON="${2:-}"; shift 2 ;;
    --help|-h) usage ;;
    --) shift; break ;;
    -*) echo "unknown option: $1" >&2; usage ;;
    *) break ;;
  esac
done

SOURCE_DIR="${1:-}"
PROFILE="${2:-mimifit-test}"
TARGET="${LAVENDER_TARGET:-root@lavender}"
SSH_BIN="${LAVENDER_SSH_BIN:-ssh}"
RSYNC_BIN="${LAVENDER_RSYNC_BIN:-rsync}"
RSYNC_RSH="${LAVENDER_RSYNC_RSH:-ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10}"
SSH=("$SSH_BIN" -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10)

[[ -n "$SOURCE_DIR" ]] || usage
SOURCE_DIR="$(cd "$SOURCE_DIR" && pwd)"
[[ -d "$SOURCE_DIR/.git" ]] || { echo "source is not a Git checkout: $SOURCE_DIR" >&2; exit 1; }
[[ "$ARTIFACT_MODE" == "none" || "$ARTIFACT_MODE" == "pull" ]] || { echo "invalid artifact mode: $ARTIFACT_MODE" >&2; exit 2; }
[[ -z "$DESTINATION" || "$ARTIFACT_MODE" == "pull" ]] || { echo "destination is only valid in pull mode" >&2; exit 2; }
[[ -z "$DESTINATION" || "$DESTINATION" == /* ]] || { echo "destination must be absolute" >&2; exit 2; }
[[ -z "$RESULT_JSON" || "$RESULT_JSON" == /* ]] || { echo "result-json must be absolute" >&2; exit 2; }

[[ "$PROFILE" =~ ^[a-z0-9][a-z0-9._-]*$ ]] || { echo "invalid profile: $PROFILE" >&2; exit 2; }
case "$PROFILE" in
  mimifit-test|mimifit-debug|mimifit-lab|mimifit-lab-test-apks|mimifit-lint|project|project-*) ;;
  *) echo "unsupported profile: $PROFILE" >&2; exit 2 ;;
esac

if [[ -z "$BUILD_ID" ]]; then
  BUILD_ID="lavender-$(date -u +%Y%m%dT%H%M%SZ)-$(python3 -c 'import uuid; print(uuid.uuid4().hex[:12])')"
fi
[[ "$BUILD_ID" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "invalid build id" >&2; exit 2; }

project="$(basename "$SOURCE_DIR" | tr -cs 'A-Za-z0-9._-' '-')"
project="${project%-}"
remote_dir="/var/lib/android-builder/workspaces/$project"
if [[ "$ARTIFACT_MODE" == "pull" ]]; then
  artifact_dir="${DESTINATION:-$SOURCE_DIR/.lavender-artifacts/$PROFILE}"
else
  artifact_dir=""
fi

START_EPOCH="$(date +%s)"
STARTED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
RESULT_EMITTED=0
REMOTE_JOB_STARTED=0

cancel_remote_job() {
  [[ "$REMOTE_JOB_STARTED" == 1 ]] || return 0
  REMOTE_JOB_STARTED=0
  printf '[lavender-build] cancelling remote job %s\n' "$BUILD_ID" >&2
  "${SSH[@]}" "$TARGET" \
    "/opt/android-builder/cancel-build.sh $(printf '%q' "$BUILD_ID")" >&2 || true
}

emit_result() {
  local status="$1" exit_code="$2"
  local finished_at end_epoch duration_ms json
  finished_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  end_epoch="$(date +%s)"
  duration_ms="$(( (end_epoch - START_EPOCH) * 1000 ))"
  json="$(python3 - "$BUILD_ID" "$status" "$exit_code" "$STARTED_AT" "$finished_at" "$duration_ms" "$project" "$PROFILE" "$ARTIFACT_MODE" "$artifact_dir" "$remote_dir" <<'PY'
import json, sys
(build_id, status, exit_code, started_at, finished_at, duration_ms,
 project, profile, artifact_mode, artifact_dir, remote_dir) = sys.argv[1:]
print(json.dumps({
    "buildId": build_id,
    "status": status,
    "exitCode": int(exit_code),
    "startedAt": started_at,
    "finishedAt": finished_at,
    "durationMs": int(duration_ms),
    "project": project,
    "profile": profile,
    "artifactMode": artifact_mode,
    "artifactDir": artifact_dir or None,
    "remoteDir": remote_dir,
    "deviceOperationPerformed": False,
}, separators=(",", ":")))
PY
)"
  if [[ -n "$RESULT_JSON" ]]; then
    mkdir -p "$(dirname "$RESULT_JSON")"
    printf '%s\n' "$json" > "$RESULT_JSON.tmp"
    mv "$RESULT_JSON.tmp" "$RESULT_JSON"
  fi
  printf '[lavender-build-result] %s\n' "$json"
  RESULT_EMITTED=1
}

on_signal() {
  local code="$1"
  # A cancelled pull may have copied only part of the current output. Cancel
  # the registered remote process group, then remove local partial output.
  cancel_remote_job
  [[ -z "$artifact_dir" ]] || rm -rf "$artifact_dir"
  if [[ "$RESULT_EMITTED" == 0 ]]; then
    emit_result "cancelled" "$code"
  fi
  trap - INT TERM
  exit "$code"
}
trap 'on_signal 130' INT
trap 'on_signal 143' TERM

run_pipeline() {
  if [[ "$ARTIFACT_MODE" == "pull" ]]; then
    # Remove the requested destination before the remote attempt. A failed build
    # must never leave an older APK looking like the current result.
    rm -rf "$artifact_dir"
  fi

  printf '[lavender-build] build-id: %s\n' "$BUILD_ID"
  printf '[lavender-build] syncing %s to %s:%s\n' "$SOURCE_DIR" "$TARGET" "$remote_dir"
  "${SSH[@]}" "$TARGET" "install -d -m 0755 $(printf '%q' "$remote_dir")" || return $?
  "$RSYNC_BIN" -rlptDz --delete -e "$RSYNC_RSH" \
    --exclude '.DS_Store' \
    --exclude '._*' \
    --exclude '.lavender-artifacts/' \
    --exclude '.dart_tool/' \
    --exclude '.expo/' \
    --exclude '.gradle/' \
    --exclude '**/.gradle/' \
    --exclude '**/build/' \
    --exclude 'node_modules/' \
    "$SOURCE_DIR/" "$TARGET:$remote_dir/" || return $?
  "${SSH[@]}" "$TARGET" "chown -R root:root $(printf '%q' "$remote_dir")" || return $?
  if [[ "$ARTIFACT_MODE" == "pull" ]]; then
    # Delete only known output/report locations before the build. This prevents
    # a successful command that produced no new APK from exposing an older one.
    "${SSH[@]}" "$TARGET" "rm -rf \
$(printf '%q' "$remote_dir/apps/android/app/build/outputs") \
$(printf '%q' "$remote_dir/apps/android/app/build/reports") \
$(printf '%q' "$remote_dir/apps/android/app/build/test-results") \
$(printf '%q' "$remote_dir/build/app/outputs") \
$(printf '%q' "$remote_dir/dist")" || return $?
  fi

  printf '[lavender-build] running profile %s\n' "$PROFILE"
  REMOTE_JOB_STARTED=1
  "${SSH[@]}" "$TARGET" \
    "/opt/android-builder/run-profile.sh $(printf '%q' "$project") $(printf '%q' "$PROFILE") $(printf '%q' "$BUILD_ID")"
  local profile_code=$?
  if [[ "$profile_code" -ne 0 ]]; then
    cancel_remote_job
    return "$profile_code"
  fi
  REMOTE_JOB_STARTED=0

  if [[ "$ARTIFACT_MODE" == "none" ]]; then
    printf '[lavender-build] build-only: no artifacts requested\n'
    return 0
  fi

  mkdir -p "$artifact_dir"
  local relative
  for relative in \
    apps/android/app/build/outputs \
    apps/android/app/build/reports \
    apps/android/app/build/test-results \
    build/app/outputs \
    dist; do
    if "${SSH[@]}" "$TARGET" "test -e $(printf '%q' "$remote_dir/$relative")"; then
      mkdir -p "$artifact_dir/$(dirname "$relative")"
      "$RSYNC_BIN" -rlptDz -e "$RSYNC_RSH" \
        "$TARGET:$remote_dir/$relative" "$artifact_dir/$(dirname "$relative")/" || return $?
    fi
  done
  printf '[lavender-build] artifacts: %s\n' "$artifact_dir"
}

set +e
run_pipeline
exit_code=$?
set -e
if [[ "$exit_code" -ne 0 ]]; then
  [[ -z "$artifact_dir" ]] || rm -rf "$artifact_dir"
  emit_result "failed" "$exit_code"
  exit "$exit_code"
fi

emit_result "succeeded" 0

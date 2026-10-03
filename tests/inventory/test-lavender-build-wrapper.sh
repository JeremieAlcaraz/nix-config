#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BUILD="$ROOT/hosts/lavender/scripts/build.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "Lavender build wrapper test failed: $*" >&2; exit 1; }

BIN="$TMP/bin"
REMOTE="$TMP/remote"
LOG="$TMP/transport.log"
mkdir -p "$BIN" "$REMOTE"

cat > "$BIN/fake-ssh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
command="${*: -1}"
printf 'ssh %s\n' "$command" >> "$FAKE_TRANSPORT_LOG"
if [[ "${FAKE_SSH_UNAVAILABLE:-0}" == 1 ]]; then
  exit 255
fi
if [[ "$command" == /opt/android-builder/run-profile.sh* ]]; then
  read -r _ project profile build_id <<< "$command"
  printf 'profile project=%s profile=%s build_id=%s\n' "$project" "$profile" "$build_id" >> "$FAKE_TRANSPORT_LOG"
  if [[ "${FAKE_BUILD_SLEEP:-0}" == 1 ]]; then
    sleep 30
  fi
  if [[ "${FAKE_BUILD_EXIT:-0}" -ne 0 ]]; then
    exit "$FAKE_BUILD_EXIT"
  fi
  if [[ "${FAKE_CREATE_ARTIFACT:-0}" == 1 ]]; then
    out="$FAKE_REMOTE_ROOT/var/lib/android-builder/workspaces/$project/apps/android/app/build/outputs/apk/debug"
    mkdir -p "$out"
    printf 'fake-apk-%s\n' "$build_id" > "$out/app-debug.apk"
  fi
  exit 0
fi
if [[ "$command" == /opt/android-builder/cancel-build.sh* ]]; then
  printf 'cancel %s\n' "$command" >> "$FAKE_TRANSPORT_LOG"
  exit 0
fi
if [[ "$command" == chown\ * ]]; then
  exit 0
fi
translated="${command//\/var\/lib\/android-builder/$FAKE_REMOTE_ROOT\/var\/lib\/android-builder}"
bash -c "$translated"
EOF
chmod +x "$BIN/fake-ssh"

cat > "$BIN/fake-rsync" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
args=("$@")
source="${args[${#args[@]}-2]}"
destination="${args[${#args[@]}-1]}"
printf 'rsync %s -> %s\n' "$source" "$destination" >> "$FAKE_TRANSPORT_LOG"
if [[ "$destination" == *:* ]]; then
  remote_path="${destination#*:}"
  mapped="$FAKE_REMOTE_ROOT$remote_path"
  mkdir -p "$mapped"
  cp -R "${source%/}/." "$mapped/"
elif [[ "$source" == *:* ]]; then
  remote_path="${source#*:}"
  mapped="$FAKE_REMOTE_ROOT$remote_path"
  mkdir -p "$destination"
  cp -R "$mapped" "$destination/"
else
  echo "unexpected fake rsync direction" >&2
  exit 2
fi
EOF
chmod +x "$BIN/fake-rsync"

PROJECT="$TMP/project with spaces"
mkdir -p "$PROJECT/.git"
printf 'fixture\n' > "$PROJECT/source.txt"
export FAKE_REMOTE_ROOT="$REMOTE"
export FAKE_TRANSPORT_LOG="$LOG"
export LAVENDER_SSH_BIN="$BIN/fake-ssh"
export LAVENDER_RSYNC_BIN="$BIN/fake-rsync"
export LAVENDER_RSYNC_RSH="fake"
export FAKE_CREATE_ARTIFACT=1

# Build-only: execute remotely, write a result, but never pull or create artifacts.
NONE_RESULT="$TMP/none-result.json"
"$BUILD" --artifact-mode none --build-id test-none --result-json "$NONE_RESULT" "$PROJECT" mimifit-debug >/dev/null
[[ "$(jq -r '.status' "$NONE_RESULT")" == succeeded ]] || fail "build-only result is not succeeded"
[[ "$(jq -r '.artifactMode' "$NONE_RESULT")" == none ]] || fail "build-only mode missing from result"
[[ "$(grep -c '^rsync ' "$LOG")" == 1 ]] || fail "build-only unexpectedly pulled artifacts"
[[ ! -e "$PROJECT/.lavender-artifacts/mimifit-debug" ]] || fail "build-only created an artifact directory"
grep -Fq 'build_id=test-none' "$LOG" || fail "build id was not propagated remotely"

# Project-owned named profiles are accepted and propagated as one safe token.
: > "$LOG"
"$BUILD" --artifact-mode none --build-id test-project-profile --result-json "$TMP/project-result.json" "$PROJECT" project-debug >/dev/null
grep -Fq 'profile=project-debug' "$LOG" || fail "project-owned profile was not propagated remotely"
if "$BUILD" --artifact-mode none "$PROJECT" 'project-debug;touch-bad' >/dev/null 2>&1; then
  fail "unsafe project-owned profile was accepted"
fi

# Pull mode: preserve paths with spaces and retrieve the current build output.
: > "$LOG"
PULL_DEST="$TMP/artifacts with spaces/current"
PULL_RESULT="$TMP/pull-result.json"
"$BUILD" --artifact-mode pull --destination "$PULL_DEST" --build-id test-pull --result-json "$PULL_RESULT" "$PROJECT" mimifit-debug >/dev/null
APK="$PULL_DEST/apps/android/app/build/outputs/apk/debug/app-debug.apk"
[[ -f "$APK" ]] || fail "pulled APK is missing"
grep -Fq 'fake-apk-test-pull' "$APK" || fail "pulled APK does not belong to current build"
[[ "$(jq -r '.artifactDir' "$PULL_RESULT")" == "$PULL_DEST" ]] || fail "structured result lost destination"
[[ "$(grep -c '^rsync ' "$LOG")" -ge 2 ]] || fail "pull mode did not retrieve artifacts"

# Failed build: remove stale destination before the attempt and expose no old APK.
STALE_DEST="$TMP/stale artifacts"
mkdir -p "$STALE_DEST"
printf 'old' > "$STALE_DEST/old.apk"
FAILED_RESULT="$TMP/failed-result.json"
export FAKE_BUILD_EXIT=17
set +e
"$BUILD" --artifact-mode pull --destination "$STALE_DEST" --build-id test-failed --result-json "$FAILED_RESULT" "$PROJECT" mimifit-debug >/dev/null
code=$?
set -e
[[ "$code" == 17 ]] || fail "failed build exit code was not preserved"
[[ ! -e "$STALE_DEST" ]] || fail "stale artifact destination survived failed build"
[[ "$(jq -r '.status' "$FAILED_RESULT")" == failed ]] || fail "failed status missing from result"
[[ "$(jq -r '.exitCode' "$FAILED_RESULT")" == 17 ]] || fail "failed exit code missing from result"
unset FAKE_BUILD_EXIT

# Unavailable transport: preserve SSH code 255, remove stale output and never fall back.
UNAVAILABLE_DEST="$TMP/unavailable artifacts"
mkdir -p "$UNAVAILABLE_DEST"
printf 'old' > "$UNAVAILABLE_DEST/old.apk"
export FAKE_SSH_UNAVAILABLE=1
set +e
"$BUILD" --artifact-mode pull --destination "$UNAVAILABLE_DEST" --build-id test-unavailable \
  --result-json "$TMP/unavailable-result.json" "$PROJECT" mimifit-debug >/dev/null
code=$?
set -e
[[ "$code" == 255 ]] || fail "unavailable transport code was not preserved"
[[ ! -e "$UNAVAILABLE_DEST" ]] || fail "unavailable transport retained stale artifacts"
unset FAKE_SSH_UNAVAILABLE

# Cancellation: terminate the complete local process group and reject partial output.
cat > "$TMP/setsid-exec.py" <<'PY'
#!/usr/bin/env python3
import os,sys
os.setsid()
os.execv(sys.argv[1], sys.argv[1:])
PY
chmod +x "$TMP/setsid-exec.py"
CANCEL_DEST="$TMP/cancelled artifacts"
mkdir -p "$CANCEL_DEST"
printf 'partial' > "$CANCEL_DEST/partial.apk"
export FAKE_BUILD_SLEEP=1
"$TMP/setsid-exec.py" "$BUILD" --artifact-mode pull --destination "$CANCEL_DEST" \
  --build-id test-cancelled --result-json "$TMP/cancelled-result.json" "$PROJECT" mimifit-debug >/dev/null 2>&1 &
cancel_pid=$!
for _ in $(seq 1 50); do grep -Fq 'build_id=test-cancelled' "$LOG" && break; sleep 0.05; done
kill -TERM -- "-$cancel_pid"
set +e
wait "$cancel_pid"
code=$?
set -e
[[ "$code" == 143 ]] || fail "cancelled build returned $code instead of 143"
[[ ! -e "$CANCEL_DEST" ]] || fail "cancelled build retained partial artifacts"
[[ "$(jq -r '.status' "$TMP/cancelled-result.json")" == cancelled ]] || fail "cancelled status missing from result"
unset FAKE_BUILD_SLEEP

if "$BUILD" --artifact-mode none --destination relative "$PROJECT" mimifit-debug >/dev/null 2>&1; then
  fail "build-only accepted a destination"
fi
if "$BUILD" --artifact-mode pull --destination relative "$PROJECT" mimifit-debug >/dev/null 2>&1; then
  fail "relative destination was accepted"
fi

printf 'Lavender build wrapper tests: build-only, pull, stale failure, unavailable transport, cancellation, spaces and JSON passed\n'

#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LOCKED="$ROOT/hosts/lavender/services/android-builder/run-locked.sh"
MANAGED="$ROOT/hosts/lavender/services/android-builder/run-managed.sh"
CANCEL="$ROOT/hosts/lavender/services/android-builder/cancel-build.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "Lavender failure-boundary test failed: $*" >&2; exit 1; }

cat > "$TMP/fake-flock.py" <<'PY'
#!/usr/bin/env python3
import fcntl, os, subprocess, sys
args=sys.argv[1:]
conflict=1
i=0
while i < len(args) and args[i].startswith('-'):
    if args[i] == '--conflict-exit-code':
        conflict=int(args[i+1]); i += 2
    else:
        i += 1
lock_path=args[i]; command=args[i+1:]
os.makedirs(os.path.dirname(lock_path), exist_ok=True)
with open(lock_path, 'a+') as lock:
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        raise SystemExit(conflict)
    raise SystemExit(subprocess.call(command))
PY
cat > "$TMP/fake-setsid.py" <<'PY'
#!/usr/bin/env python3
import os, sys
os.setsid()
os.execvp(sys.argv[1], sys.argv[1:])
PY
chmod +x "$TMP/fake-flock.py" "$TMP/fake-setsid.py" "$LOCKED" "$MANAGED" "$CANCEL"

lock="$TMP/android-builder.lock"
ready="$TMP/lock-ready"
ANDROID_BUILDER_FLOCK_BIN="$TMP/fake-flock.py" ANDROID_BUILDER_LOCK_FILE="$lock" \
  "$LOCKED" bash -c 'touch "$1"; sleep 2' _ "$ready" &
holder=$!
for _ in $(seq 1 50); do [[ -e "$ready" ]] && break; sleep 0.05; done
[[ -e "$ready" ]] || fail "first lock holder did not start"
set +e
busy_output="$(ANDROID_BUILDER_FLOCK_BIN="$TMP/fake-flock.py" ANDROID_BUILDER_LOCK_FILE="$lock" "$LOCKED" true 2>&1)"
busy_code=$?
set -e
[[ "$busy_code" == 75 ]] || fail "capacity conflict returned $busy_code instead of 75"
[[ "$busy_output" == *"capacity busy"* ]] || fail "capacity conflict lacks a clear message"
wait "$holder"
ANDROID_BUILDER_FLOCK_BIN="$TMP/fake-flock.py" ANDROID_BUILDER_LOCK_FILE="$lock" "$LOCKED" true

cat > "$TMP/process-tree.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
sleep 30 &
child=$!
printf '%s %s\n' "$$" "$child" > "$PROCESS_TREE_PIDS"
wait "$child"
EOF
chmod +x "$TMP/process-tree.sh"
pids="$TMP/process-tree.pids"
set +e
PROCESS_TREE_PIDS="$pids" ANDROID_BUILDER_SETSID_BIN="$TMP/fake-setsid.py" \
ANDROID_BUILDER_TERM_GRACE_SECONDS=1 "$MANAGED" "$TMP/process-tree.sh" &
manager=$!
set -e
for _ in $(seq 1 50); do [[ -s "$pids" ]] && break; sleep 0.05; done
[[ -s "$pids" ]] || fail "managed process tree did not start"
read -r parent child < "$pids"
kill -TERM "$manager"
set +e
wait "$manager"
manager_code=$?
set -e
[[ "$manager_code" == 143 ]] || fail "managed cancellation returned $manager_code instead of 143"
sleep 0.1
kill -0 "$parent" 2>/dev/null && fail "managed parent survived cancellation"
kill -0 "$child" 2>/dev/null && fail "managed descendant survived cancellation"

# A second control connection can cancel a registered job after the original
# transport disappears.
job_dir="$TMP/jobs"
pids="$TMP/registered-tree.pids"
PROCESS_TREE_PIDS="$pids" ANDROID_BUILDER_SETSID_BIN="$TMP/fake-setsid.py" \
ANDROID_BUILDER_JOB_DIR="$job_dir" ANDROID_BUILDER_JOB_ID=registered-build \
  "$MANAGED" "$TMP/process-tree.sh" &
manager=$!
for _ in $(seq 1 50); do [[ -s "$job_dir/registered-build.pid" && -s "$pids" ]] && break; sleep 0.05; done
[[ -s "$job_dir/registered-build.pid" ]] || fail "registered job lacks a pid file"
read -r parent child < "$pids"
ANDROID_BUILDER_JOB_DIR="$job_dir" ANDROID_BUILDER_TERM_GRACE_SECONDS=1 \
  "$CANCEL" registered-build >/dev/null
set +e
wait "$manager"
manager_code=$?
set -e
[[ "$manager_code" == 143 ]] || fail "registered cancellation returned $manager_code instead of 143"
[[ ! -e "$job_dir/registered-build.pid" ]] || fail "registered job pid file survived cancellation"
kill -0 "$parent" 2>/dev/null && fail "registered job parent survived cancellation"
kill -0 "$child" 2>/dev/null && fail "registered job descendant survived cancellation"

printf 'Lavender failure boundaries: capacity conflict, process-tree and registered cancellation passed\n'

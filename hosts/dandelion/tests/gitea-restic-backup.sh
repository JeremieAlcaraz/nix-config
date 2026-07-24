#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP_SCRIPT="${GITEA_RESTIC_BACKUP_SCRIPT:-$SCRIPT_DIR/../services/gitea/scripts/gitea-restic-backup.sh}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/bin" "$TMP/state/repositories/example.git" "$TMP/state/data" "$TMP/staging" "$TMP/run"
printf 'password\n' >"$TMP/password"
printf '[gdrive]\ntype = drive\n' >"$TMP/rclone.conf"
printf 'active\n' >"$TMP/service-state"

cat >"$TMP/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
echo "$*" >>"$TEST_LOG"
case "$1" in
  is-active) [[ "$(cat "$SERVICE_STATE")" == active ]] ;;
  stop) printf 'stopped\n' >"$SERVICE_STATE" ;;
  start) printf 'active\n' >"$SERVICE_STATE" ;;
esac
EOF

cat >"$TMP/bin/rclone" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
echo "rclone $*" >>"$TEST_LOG"
[[ "${RCLONE_FAIL:-0}" != 1 ]] || exit 9
case "$1" in
  copyto) basename "$3" >"$REMOTE_STATE" ;;
  lsf) cat "$REMOTE_STATE" ;;
  deletefile) : >"$REMOTE_STATE" ;;
  rmdir) [[ "${RCLONE_RMDIR_FAIL:-0}" != 1 ]] ;;
esac
EOF

cat >"$TMP/bin/restic" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
echo "restic $*" >>"$TEST_LOG"
case "$1" in
  cat|init) exit 0 ;;
  snapshots)
    if [[ "$*" == *"--tag gitea-coherent --json"* ]]; then
      if [[ "${COHERENT_COUNT:-1}" == 0 ]]; then printf '[]\n'; else printf '[{"id":"coherent-id"}]\n'; fi
    elif [[ "$*" == *"--tag gitea-seed --json"* ]]; then
      printf '[]\n'
    elif [[ "$*" == *"--json"* ]]; then
      printf '[]\n'
    fi
    ;;
  backup)
    [[ "${RESTIC_FAIL_BACKUP:-0}" != 1 ]] || exit 12
    ;;
  forget) : ;;
esac
EOF

cat >"$TMP/bin/pg_dump" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
echo "pg_dump $*" >>"$TEST_LOG"
[[ "${PG_DUMP_FAIL:-0}" != 1 ]] || exit 13
printf 'dump\n'
EOF

cat >"$TMP/bin/curl" <<'EOF'
#!/usr/bin/env bash
[[ "${CURL_FAIL:-0}" != 1 ]]
EOF

cat >"$TMP/bin/df" <<'EOF'
#!/usr/bin/env bash
printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
printf 'test 10000000 1 9999999 1%% /\n'
EOF

cat >"$TMP/bin/hostname" <<'EOF'
#!/usr/bin/env bash
printf 'dandelion-test\n'
EOF

cat >"$TMP/bin/flock" <<'EOF'
#!/usr/bin/env bash
[[ "${FLOCK_FAIL:-0}" != 1 ]]
EOF

chmod +x "$TMP/bin"/* "$BACKUP_SCRIPT"

run_backup() {
  env \
    TEST_LOG="$TMP/log" \
    SERVICE_STATE="$TMP/service-state" \
    REMOTE_STATE="$TMP/remote-state" \
    RESTIC_BIN="$TMP/bin/restic" \
    RCLONE_BIN="$TMP/bin/rclone" \
    SYSTEMCTL_BIN="$TMP/bin/systemctl" \
    PG_DUMP_BIN="$TMP/bin/pg_dump" \
    CURL_BIN="$TMP/bin/curl" \
    DF_BIN="$TMP/bin/df" \
    HOSTNAME_BIN="$TMP/bin/hostname" \
    JQ_BIN="$(command -v jq)" \
    FLOCK_BIN="$TMP/bin/flock" \
    RESTIC_PASSWORD_FILE="$TMP/password" \
    RCLONE_CONFIG="$TMP/rclone.conf" \
    GITEA_STATE_DIR="$TMP/state" \
    STAGING_ROOT="$TMP/staging" \
    LOCK_FILE="$TMP/run/backup.lock" \
    POSTGRES_USER=test \
    MIN_FREE_KB=1 \
    "$@" \
    "$BACKUP_SCRIPT"
}

: >"$TMP/log"; : >"$TMP/remote-state"; printf 'active\n' >"$TMP/service-state"
if run_backup RCLONE_FAIL=1; then
  echo 'expected rclone preflight failure' >&2
  exit 1
fi
if grep -q '^stop ' "$TMP/log"; then
  echo 'preflight failure stopped Gitea' >&2
  exit 1
fi
[[ "$(cat "$TMP/service-state")" == active ]]

: >"$TMP/log"; : >"$TMP/remote-state"; printf 'active\n' >"$TMP/service-state"
if run_backup RESTIC_FAIL_BACKUP=1; then
  echo 'expected restic failure' >&2
  exit 1
fi
grep -q '^stop ' "$TMP/log"
grep -q '^start ' "$TMP/log"
[[ "$(cat "$TMP/service-state")" == active ]]

: >"$TMP/log"; : >"$TMP/remote-state"; printf 'active\n' >"$TMP/service-state"
run_backup
grep -q '^stop ' "$TMP/log"
grep -q '^start ' "$TMP/log"
grep -q '^restic backup ' "$TMP/log"
grep -q '^rclone rmdir gdrive:.gitea-restic-preflight ' "$TMP/log"
[[ "$(cat "$TMP/service-state")" == active ]]
[[ ! -e "$TMP/staging/current" ]]

# A cosmetic Drive directory cleanup failure must not stop a valid backup.
: >"$TMP/log"; : >"$TMP/remote-state"; printf 'active\n' >"$TMP/service-state"
run_backup RCLONE_RMDIR_FAIL=1
grep -q '^rclone rmdir gdrive:.gitea-restic-preflight ' "$TMP/log"
grep -q '^stop ' "$TMP/log"
grep -q '^start ' "$TMP/log"
[[ "$(cat "$TMP/service-state")" == active ]]

: >"$TMP/log"; : >"$TMP/remote-state"; printf 'active\n' >"$TMP/service-state"
set +e
run_backup FLOCK_FAIL=1
rc=$?
set -e
[[ "$rc" -eq 75 ]]
if grep -q '^stop ' "$TMP/log"; then
  echo 'lock contention stopped Gitea' >&2
  exit 1
fi

printf 'gitea restic backup tests: preflight fail-closed, remote directory cleanup, restart trap, success and lock paths passed\n'

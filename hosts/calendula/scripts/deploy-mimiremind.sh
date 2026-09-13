#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-plan}"
CONFIRMATION="${2:-}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
RELEASE_FILE="${CALENDULA_RELEASE_FILE:-$ROOT/hosts/calendula/services/mimiremind/release.json}"
CROCUS_HOST="${CALENDULA_CROCUS_HOST:-crocus}"
CTID="${CALENDULA_CTID:-110}"
SSH_BIN="${SSH_BIN:-ssh}"
SCP_BIN="${SCP_BIN:-scp}"
if [[ -n "${GO_BIN:-}" ]]; then
  :
elif command -v go >/dev/null 2>&1; then
  GO_BIN="$(command -v go)"
elif [[ -x /opt/homebrew/bin/go ]]; then
  GO_BIN=/opt/homebrew/bin/go
else
  echo "Go toolchain launcher not found; set GO_BIN" >&2
  exit 1
fi

case "$MODE" in
  plan|stage|backup|apply|rollback) ;;
  *) echo "Usage: $0 [plan|stage|backup|apply|rollback] [exact-confirmation]" >&2; exit 2 ;;
esac

[[ -f "$RELEASE_FILE" ]] || { echo "missing release declaration: $RELEASE_FILE" >&2; exit 1; }
SOURCE_REPO="$(jq -er '.sourceRepo' "$RELEASE_FILE")"
SOURCE_COMMIT="$(jq -er '.sourceCommit' "$RELEASE_FILE")"
GO_TOOLCHAIN="$(jq -er '.goToolchain' "$RELEASE_FILE")"
BINARY_SHA256="$(jq -er '.binarySha256' "$RELEASE_FILE")"
SERVICE="$(jq -er '.runtime.service' "$RELEASE_FILE")"
RUNTIME_DIR="$(jq -er '.runtime.directory' "$RELEASE_FILE")"
RUNTIME_BINARY="$(jq -er '.runtime.binary' "$RELEASE_FILE")"
DATABASE="$(jq -er '.runtime.database' "$RELEASE_FILE")"
ENVIRONMENT_FILE="$(jq -er '.runtime.environment' "$RELEASE_FILE")"
PORT="$(jq -er '.runtime.port' "$RELEASE_FILE")"
RELEASE_DIR="$RUNTIME_DIR/releases/$SOURCE_COMMIT"
CANDIDATE="$RELEASE_DIR/reminderd"
ROLLBACK_DIR="$RUNTIME_DIR/rollback/$SOURCE_COMMIT"
SHORT_COMMIT="${SOURCE_COMMIT:0:12}"

[[ "$SOURCE_COMMIT" =~ ^[0-9a-f]{40}$ ]] || { echo "invalid source commit" >&2; exit 1; }
[[ "$BINARY_SHA256" =~ ^[0-9a-f]{64}$ ]] || { echo "invalid binary checksum" >&2; exit 1; }
[[ "$GO_TOOLCHAIN" =~ ^go1[.][0-9]+[.][0-9]+$ ]] || { echo "invalid Go toolchain" >&2; exit 1; }
[[ "$SERVICE" == "reminderd.service" && "$RUNTIME_DIR" == "/opt/reminderd" ]] || {
  echo "runtime rename is outside this deployment lot" >&2
  exit 1
}
[[ "$RUNTIME_BINARY" == "$RUNTIME_DIR/reminderd" && "$DATABASE" == "$RUNTIME_DIR/reminders.sqlite" ]] || {
  echo "unexpected compatibility runtime paths" >&2
  exit 1
}

log() { printf '[calendula-mimiremind] %s\n' "$*"; }
remote() { "$SSH_BIN" -o BatchMode=yes "$CROCUS_HOST" "$@"; }
require_clean_repository() {
  local release_relative="${RELEASE_FILE#"$ROOT/"}"
  [[ "$release_relative" != "$RELEASE_FILE" ]] || {
    echo "runtime mutations require the repository-owned release declaration" >&2
    exit 1
  }
  [[ -z "$(git -C "$ROOT" status --porcelain=v1 --untracked-files=all)" ]] || {
    echo "infra repository must be clean before a runtime mutation" >&2
    exit 1
  }
  git -C "$ROOT" ls-files --error-unmatch "$release_relative" >/dev/null 2>&1 || {
    echo "release declaration must be committed before a runtime mutation" >&2
    exit 1
  }
  git -C "$ROOT" diff --quiet HEAD -- "$release_relative" || {
    echo "release declaration differs from committed HEAD" >&2
    exit 1
  }
}
require_confirmation() {
  local expected="$1"
  [[ "$CONFIRMATION" == "$expected" ]] || {
    echo "exact confirmation required: $0 $MODE $expected" >&2
    exit 2
  }
}

build_release() {
  local destination="$1" work source first second actual_sha
  work="$(mktemp -d)"
  source="$work/source"
  first="$work/reminderd-1"
  second="$work/reminderd-2"
  trap 'rm -rf "${work:-}"' RETURN

  git clone --quiet "$SOURCE_REPO" "$source"
  git -C "$source" checkout --quiet "$SOURCE_COMMIT"
  [[ "$(git -C "$source" rev-parse HEAD)" == "$SOURCE_COMMIT" ]] || { echo "source checkout mismatch" >&2; return 1; }

  for output in "$first" "$second"; do
    (
      cd "$source"
      env GOTOOLCHAIN="$GO_TOOLCHAIN" GOOS=linux GOARCH=amd64 CGO_ENABLED=0 \
        "$GO_BIN" build -trimpath -buildvcs=false -ldflags='-s -w' -o "$output" .
    )
  done
  cmp "$first" "$second" || { echo "non-deterministic MimiRemind build" >&2; return 1; }
  actual_sha="$(shasum -a 256 "$first" | awk '{print $1}')"
  [[ "$actual_sha" == "$BINARY_SHA256" ]] || {
    echo "binary checksum mismatch: expected $BINARY_SHA256, got $actual_sha" >&2
    return 1
  }
  install -m 0755 "$first" "$destination"
  rm -rf "$work"
  trap - RETURN
}

print_plan() {
  cat <<EOF
Calendula MimiRemind compatibility deployment
  mode:             $MODE
  CT:               $CROCUS_HOST/$CTID (hostname calendula)
  source:           $SOURCE_REPO
  commit:           $SOURCE_COMMIT
  toolchain:        $GO_TOOLCHAIN
  binary sha256:    $BINARY_SHA256
  systemd service:  $SERVICE (preserved)
  runtime binary:   $RUNTIME_BINARY (preserved)
  SQLite database:  $DATABASE (never replaced by a normal binary rollout)
  candidate:        $CANDIDATE
  rollback bundle:  $ROLLBACK_DIR

Approval boundaries:
  stage:    $0 stage stage:$SOURCE_COMMIT
  backup:   $0 backup backup:$SOURCE_COMMIT
  apply:    $0 apply apply:$SOURCE_COMMIT
  rollback: $0 rollback rollback:$SOURCE_COMMIT
EOF
}

if [[ "$MODE" == plan ]]; then
  print_plan
  work_binary="$(mktemp)"
  trap 'rm -f "$work_binary"' EXIT
  log "building twice and verifying the declared checksum"
  build_release "$work_binary"
  log "plan verified; no SSH connection or runtime mutation performed"
  exit 0
fi

if [[ "$MODE" == stage ]]; then
  require_confirmation "stage:$SOURCE_COMMIT"
  require_clean_repository
  work="$(mktemp -d)"
  trap 'rm -rf "$work"' EXIT
  build_release "$work/reminderd"
  cp "$RELEASE_FILE" "$work/release.json"

  remote "pct status '$CTID' | grep -q 'status: running'; pct exec '$CTID' -- systemctl is-active --quiet '$SERVICE'; pct exec '$CTID' -- test -f '$DATABASE'"
  remote "rm -rf '/tmp/calendula-mimiremind-$SHORT_COMMIT'; install -d -m 0700 '/tmp/calendula-mimiremind-$SHORT_COMMIT'"
  "$SCP_BIN" -q "$work/reminderd" "$work/release.json" "$CROCUS_HOST:/tmp/calendula-mimiremind-$SHORT_COMMIT/"
  remote "pct exec '$CTID' -- install -d -m 0755 '$RELEASE_DIR'; pct push '$CTID' '/tmp/calendula-mimiremind-$SHORT_COMMIT/reminderd' '$CANDIDATE' --perms 0755; pct push '$CTID' '/tmp/calendula-mimiremind-$SHORT_COMMIT/release.json' '$RELEASE_DIR/release.json' --perms 0644; rm -rf '/tmp/calendula-mimiremind-$SHORT_COMMIT'; pct exec '$CTID' -- sh -lc 'echo \"$BINARY_SHA256  $CANDIDATE\" | sha256sum -c -'"
  log "candidate staged without restarting $SERVICE"
  exit 0
fi

if [[ "$MODE" == backup ]]; then
  require_confirmation "backup:$SOURCE_COMMIT"
  require_clean_repository
  remote "pct exec '$CTID' -- bash -s -- '$SERVICE' '$RUNTIME_BINARY' '$DATABASE' '$CANDIDATE' '$BINARY_SHA256' '$ROLLBACK_DIR' '$SOURCE_COMMIT'" <<'REMOTE_BACKUP'
set -euo pipefail
SERVICE="$1"; RUNTIME_BINARY="$2"; DATABASE="$3"; CANDIDATE="$4"; EXPECTED_SHA="$5"; ROLLBACK_DIR="$6"; SOURCE_COMMIT="$7"
exec 9>/run/calendula-mimiremind-deploy.lock
flock -n 9 || { echo "another Calendula deployment step is running" >&2; exit 75; }
systemctl is-active --quiet "$SERVICE"
test -f "$DATABASE" -a -x "$RUNTIME_BINARY" -a -x "$CANDIDATE"
echo "$EXPECTED_SHA  $CANDIDATE" | sha256sum -c - >/dev/null
systemctl is-enabled --quiet reminderd-restic-backup.timer
systemctl is-active --quiet reminderd-restic-backup.timer
test "$(systemctl show reminderd-restic-backup.service -p Result --value)" = success
install -d -m 0700 "$ROLLBACK_DIR"
install -m 0755 "$RUNTIME_BINARY" "$ROLLBACK_DIR/reminderd.before"
old_sha="$(sha256sum "$ROLLBACK_DIR/reminderd.before" | awk '{print $1}')"
python3 - "$DATABASE" "$ROLLBACK_DIR/reminders.sqlite.before.tmp" "$ROLLBACK_DIR/reminders.sqlite.before" <<'PY'
import os, sqlite3, sys
source, temporary, destination = sys.argv[1:]
read = sqlite3.connect(f"file:{source}?mode=ro", uri=True)
write = sqlite3.connect(temporary)
with write:
    read.backup(write)
assert write.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
write.close(); read.close()
os.chmod(temporary, 0o600)
os.replace(temporary, destination)
PY
db_sha="$(sha256sum "$ROLLBACK_DIR/reminders.sqlite.before" | awk '{print $1}')"
row_count="$(python3 - "$DATABASE" <<'PY'
import sqlite3, sys
connection=sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)
print(connection.execute("SELECT count(*) FROM reminders").fetchone()[0])
connection.close()
PY
)"
python3 - "$ROLLBACK_DIR/manifest.json.tmp" "$SOURCE_COMMIT" "$old_sha" "$db_sha" "$row_count" <<'PY'
import json, os, sys
path, commit, binary_sha, database_sha, row_count = sys.argv[1:]
payload={"targetCommit":commit,"previousBinarySha256":binary_sha,"databaseBackupSha256":database_sha,"reminderRowCount":int(row_count)}
with open(path,"w") as handle: json.dump(payload,handle,indent=2); handle.write("\n")
os.chmod(path,0o600)
PY
mv "$ROLLBACK_DIR/manifest.json.tmp" "$ROLLBACK_DIR/manifest.json"
sha256sum "$ROLLBACK_DIR/reminderd.before" "$ROLLBACK_DIR/reminders.sqlite.before"
echo "rollback bundle ready: $ROLLBACK_DIR"
REMOTE_BACKUP
  log "rollback binary and coherent SQLite safety copy verified; service was not restarted"
  exit 0
fi

if [[ "$MODE" == apply ]]; then
  require_confirmation "apply:$SOURCE_COMMIT"
  require_clean_repository
  remote "pct exec '$CTID' -- bash -s -- '$SERVICE' '$RUNTIME_BINARY' '$DATABASE' '$ENVIRONMENT_FILE' '$PORT' '$CANDIDATE' '$BINARY_SHA256' '$ROLLBACK_DIR' '$SOURCE_COMMIT'" <<'REMOTE_APPLY'
set -euo pipefail
SERVICE="$1"; RUNTIME_BINARY="$2"; DATABASE="$3"; ENVIRONMENT_FILE="$4"; PORT="$5"; CANDIDATE="$6"; EXPECTED_SHA="$7"; ROLLBACK_DIR="$8"; SOURCE_COMMIT="$9"
RUNTIME_DIR="$(dirname "$RUNTIME_BINARY")"
exec 9>/run/calendula-mimiremind-deploy.lock
flock -n 9 || { echo "another Calendula deployment step is running" >&2; exit 75; }
test -x "$CANDIDATE" -a -x "$ROLLBACK_DIR/reminderd.before" -a -f "$ROLLBACK_DIR/reminders.sqlite.before" -a -f "$ROLLBACK_DIR/manifest.json" -a -f "$ENVIRONMENT_FILE"
echo "$EXPECTED_SHA  $CANDIDATE" | sha256sum -c - >/dev/null
[[ "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["targetCommit"])' "$ROLLBACK_DIR/manifest.json")" == "$SOURCE_COMMIT" ]]
before_rows="$(python3 - "$DATABASE" <<'PY'
import sqlite3, sys
connection=sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)
assert connection.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
print(connection.execute("SELECT count(*) FROM reminders").fetchone()[0])
connection.close()
PY
)"
swapped=0
rollback_on_error() {
  status=$?
  trap - ERR
  if [[ "$swapped" == 1 ]]; then
    echo "deployment check failed; restoring previous binary" >&2
    systemctl stop "$SERVICE" || true
    install -m 0755 "$ROLLBACK_DIR/reminderd.before" "$RUNTIME_BINARY.new"
    mv "$RUNTIME_BINARY.new" "$RUNTIME_BINARY"
  else
    echo "deployment failed before binary swap; ensuring the existing service is running" >&2
  fi
  systemctl start "$SERVICE" || true
  for _ in $(seq 1 30); do curl -fsS --max-time 2 "http://127.0.0.1:$PORT/health" >/dev/null 2>&1 && break; sleep 1; done
  systemctl is-active --quiet "$SERVICE"
  curl -fsS --max-time 5 "http://127.0.0.1:$PORT/health" >/dev/null
  exit "$status"
}
trap rollback_on_error ERR
systemctl is-active --quiet "$SERVICE"
systemctl stop "$SERVICE"
install -m 0755 "$CANDIDATE" "$RUNTIME_BINARY.new"
mv "$RUNTIME_BINARY.new" "$RUNTIME_BINARY"
swapped=1
systemctl start "$SERVICE"
for _ in $(seq 1 30); do curl -fsS --max-time 2 "http://127.0.0.1:$PORT/ready" >/dev/null 2>&1 && break; sleep 1; done
systemctl is-active --quiet "$SERVICE"
curl -fsS --max-time 5 "http://127.0.0.1:$PORT/health" >/dev/null
curl -fsS --max-time 5 "http://127.0.0.1:$PORT/ready" >/dev/null
[[ "$(curl -sS -o /dev/null -w '%{http_code}' --max-time 5 "http://127.0.0.1:$PORT/metrics")" == 401 ]]
dashboard_headers="$(mktemp)"
dashboard_body="$(mktemp)"
[[ "$(curl -sS -D "$dashboard_headers" -o "$dashboard_body" -w '%{http_code}' --max-time 5 "http://127.0.0.1:$PORT/dashboard")" == 303 ]]
grep -Eqi '^location:[[:space:]]*/dashboard/login' "$dashboard_headers"
[[ "$(curl -sS -D "$dashboard_headers" -o "$dashboard_body" -w '%{http_code}' --max-time 5 "http://127.0.0.1:$PORT/dashboard/login")" == 200 ]]
grep -Fq 'MimiRemind' "$dashboard_body"
grep -Eqi '^content-security-policy:' "$dashboard_headers"
! grep -Eq 'MIMIREMIND_API_TOKEN|REMINDERD_API_TOKEN|Bearer ' "$dashboard_body"
rm -f "$dashboard_headers" "$dashboard_body"
set -a
# shellcheck source=/dev/null
. "$ENVIRONMENT_FILE"
set +a
API_TOKEN="${MIMIREMIND_API_TOKEN:-${REMINDERD_API_TOKEN:-}}"
[[ -n "$API_TOKEN" ]]
curl -fsS --max-time 5 "http://127.0.0.1:$PORT/metrics" -H "Authorization: Bearer $API_TOKEN" | grep -q '^mimiremind_database_up 1$'
unset API_TOKEN MIMIREMIND_API_TOKEN REMINDERD_API_TOKEN
echo "$EXPECTED_SHA  $RUNTIME_BINARY" | sha256sum -c - >/dev/null
after_rows="$(python3 - "$DATABASE" <<'PY'
import sqlite3, sys
connection=sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)
assert connection.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
print(connection.execute("SELECT count(*) FROM reminders").fetchone()[0])
assert connection.execute("SELECT count(*) FROM sqlite_master WHERE type='table' AND name='reminder_deliveries'").fetchone()[0] == 1
connection.close()
PY
)"
[[ "$after_rows" == "$before_rows" ]]
python3 - "$RUNTIME_DIR/deployed-release.json.tmp" "$SOURCE_COMMIT" "$EXPECTED_SHA" "$before_rows" <<'PY'
import json, os, sys
path, commit, sha, rows = sys.argv[1:]
with open(path,"w") as handle: json.dump({"sourceCommit":commit,"binarySha256":sha,"reminderRowCount":int(rows)},handle,indent=2); handle.write("\n")
os.chmod(path,0o644)
PY
mv "$RUNTIME_DIR/deployed-release.json.tmp" "$RUNTIME_DIR/deployed-release.json"
trap - ERR
echo "MimiRemind compatibility deployment verified"
REMOTE_APPLY
  log "MimiRemind deployed under preserved reminderd runtime names"
  exit 0
fi

require_confirmation "rollback:$SOURCE_COMMIT"
require_clean_repository
remote "pct exec '$CTID' -- bash -s -- '$SERVICE' '$RUNTIME_BINARY' '$PORT' '$ROLLBACK_DIR'" <<'REMOTE_ROLLBACK'
set -euo pipefail
SERVICE="$1"; RUNTIME_BINARY="$2"; PORT="$3"; ROLLBACK_DIR="$4"
exec 9>/run/calendula-mimiremind-deploy.lock
flock -n 9 || { echo "another Calendula deployment step is running" >&2; exit 75; }
test -x "$ROLLBACK_DIR/reminderd.before" -a -f "$ROLLBACK_DIR/manifest.json"
expected="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["previousBinarySha256"])' "$ROLLBACK_DIR/manifest.json")"
echo "$expected  $ROLLBACK_DIR/reminderd.before" | sha256sum -c - >/dev/null
systemctl stop "$SERVICE"
install -m 0755 "$ROLLBACK_DIR/reminderd.before" "$RUNTIME_BINARY.new"
mv "$RUNTIME_BINARY.new" "$RUNTIME_BINARY"
systemctl start "$SERVICE"
for _ in $(seq 1 30); do curl -fsS --max-time 2 "http://127.0.0.1:$PORT/health" >/dev/null 2>&1 && break; sleep 1; done
systemctl is-active --quiet "$SERVICE"
curl -fsS --max-time 5 "http://127.0.0.1:$PORT/health" >/dev/null
echo "$expected  $RUNTIME_BINARY" | sha256sum -c - >/dev/null
echo "previous binary restored; SQLite was left in place"
REMOTE_ROLLBACK
log "binary rollback verified"

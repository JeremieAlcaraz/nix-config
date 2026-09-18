#!/usr/bin/env bash
set -euo pipefail
trap 'printf "initial data apply failed at line %s (exit %s)\n" "$LINENO" "$?" >&2' ERR

STAGE="${1:-}"
[[ "$(id -u)" == 0 && -d "$STAGE" ]] || { echo "apply-initial-data must run as root with a staging directory" >&2; exit 1; }
for file in initial-data.conf validate-initial-data.sh check-initial-data.sh; do
  [[ -f "$STAGE/$file" && ! -L "$STAGE/$file" ]] || { echo "missing or unsafe staged file: $file" >&2; exit 1; }
done
# shellcheck disable=SC1091
source "$STAGE/initial-data.conf"
ARCHIVE="$STAGE/artifacts/$MIMIJOB_INITIAL_SNAPSHOT"
TARGET=/var/lib/mimijob/pocketbase
ROLLBACKS=/var/lib/mimijob/rollbacks
MARKER=/var/lib/mimijob/initial-import.json
SERVICE=mimijob.service

[[ ! -e "$MARKER" ]] || { echo "initial data import is already certified; refusing to repeat it" >&2; exit 1; }
[[ -x /opt/infra/mimijob/check-runtime.sh ]] || { echo "certified Mimijob runtime check is missing" >&2; exit 1; }
[[ -d "$TARGET" && ! -L "$TARGET" && -f "$TARGET/data.db" ]] || { echo "canonical PocketBase directory is missing or unsafe" >&2; exit 1; }
"$STAGE/validate-initial-data.sh" "$ARCHIVE"
/opt/infra/mimijob/check-runtime.sh
python3 - "$TARGET/data.db" <<'PY'
import sqlite3
import sys
connection = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)
try:
    if connection.execute("PRAGMA quick_check").fetchall() != [("ok",)]:
        raise SystemExit("pre-import PocketBase quick_check failed")
finally:
    connection.close()
PY

install -d -m 0700 -o root -g root "$ROLLBACKS"
IMPORT_ROOT="$(mktemp -d /var/lib/mimijob/.initial-import.XXXXXX)"
chmod 0700 "$IMPORT_ROOT"
ROLLBACK_PATH=""
marker_tmp=""
service_stopped=false
old_moved=false
new_promoted=false
marker_installed=false
success=false
cleanup() {
  rc=$?
  trap - EXIT ERR
  if [[ "$success" != true ]]; then
    [[ -z "$marker_tmp" ]] || rm -f "$marker_tmp"
    if [[ "$marker_installed" == true ]]; then rm -f "$MARKER"; fi
    if [[ "$service_stopped" == true ]]; then systemctl stop "$SERVICE" >/dev/null 2>&1 || true; fi
    if [[ "$new_promoted" == true && -d "$TARGET" ]]; then rm -rf "$TARGET"; fi
    if [[ "$old_moved" == true && -n "$ROLLBACK_PATH" && -d "$ROLLBACK_PATH/pocketbase" ]]; then
      mv "$ROLLBACK_PATH/pocketbase" "$TARGET"
    fi
    if [[ "$service_stopped" == true ]]; then systemctl start "$SERVICE" >/dev/null 2>&1 || true; fi
    if [[ -n "$ROLLBACK_PATH" && -d "$ROLLBACK_PATH" ]]; then rmdir "$ROLLBACK_PATH" >/dev/null 2>&1 || true; fi
  fi
  rm -rf "$IMPORT_ROOT"
  exit "$rc"
}
trap cleanup EXIT

COPYFILE_DISABLE=1 tar --exclude='._*' --exclude='*/._*' -xzf "$ARCHIVE" -C "$IMPORT_ROOT"
PROMOTED_SOURCE="$IMPORT_ROOT/mimijob-pocketbase-snapshot/pocketbase"
[[ -d "$PROMOTED_SOURCE" && ! -L "$PROMOTED_SOURCE" ]] || { echo "fresh promotion directory is missing or unsafe" >&2; exit 1; }
[[ -z "$(find "$PROMOTED_SOURCE" -type l -print -quit)" ]] || { echo "fresh promotion directory contains a symlink" >&2; exit 1; }
if command -v sha256sum >/dev/null 2>&1; then fresh_digest="$(sha256sum "$PROMOTED_SOURCE/data.db" | awk '{print $1}')";
else fresh_digest="$(shasum -a 256 "$PROMOTED_SOURCE/data.db" | awk '{print $1}')"; fi
[[ "$fresh_digest" == "$MIMIJOB_INITIAL_DATA_DB_SHA256" ]] || { echo "fresh promotion database digest differs" >&2; exit 1; }
chown -R mimijob:mimijob "$PROMOTED_SOURCE"
find "$PROMOTED_SOURCE" -type d -exec chmod 0750 {} +
find "$PROMOTED_SOURCE" -type f -exec chmod 0640 {} +

stamp="$(date -u +%Y%m%dT%H%M%SZ)-$$"
ROLLBACK_PATH="$ROLLBACKS/pre-initial-import-$stamp"
install -d -m 0700 -o root -g root "$ROLLBACK_PATH"
service_stopped=true
systemctl stop "$SERVICE"
! systemctl is-active --quiet "$SERVICE" || { echo "Mimijob writer did not stop" >&2; exit 1; }
for port in 5174 8092 8093; do
  if ss -ltnH "( sport = :$port )" | grep -q .; then echo "port $port remains open after writer stop" >&2; exit 1; fi
done
mv "$TARGET" "$ROLLBACK_PATH/pocketbase"
old_moved=true
mv "$PROMOTED_SOURCE" "$TARGET"
new_promoted=true

wait_runtime() {
  local output="$IMPORT_ROOT/runtime-check.log"
  for _ in $(seq 1 90); do
    if /opt/infra/mimijob/check-runtime.sh >"$output" 2>&1; then rm -f "$output"; return 0; fi
    sleep 1
  done
  cat "$output" >&2
  return 1
}
systemctl start "$SERVICE"
wait_runtime
"$STAGE/check-initial-data.sh" "$TARGET/data.db" baseline
systemctl restart "$SERVICE"
wait_runtime
"$STAGE/check-initial-data.sh" "$TARGET/data.db" baseline

install -m 0644 -o root -g root "$STAGE/initial-data.conf" /opt/infra/mimijob/initial-data.conf
install -m 0755 -o root -g root "$STAGE/check-initial-data.sh" /opt/infra/mimijob/check-initial-data.sh
marker_tmp="$(mktemp /var/lib/mimijob/.initial-import-marker.XXXXXX)"
jq -n \
  --arg appliedAt "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --arg archiveSha256 "$MIMIJOB_INITIAL_ARCHIVE_SHA256" \
  --arg sourceDataDbSha256 "$MIMIJOB_INITIAL_DATA_DB_SHA256" \
  --arg rollbackPath "$ROLLBACK_PATH" \
  --argjson users "$MIMIJOB_EXPECTED_USERS" \
  --argjson jobPosts "$MIMIJOB_EXPECTED_JOB_POSTS" \
  --argjson profileSettings "$MIMIJOB_EXPECTED_PROFILE_SETTINGS" \
  --argjson applicationProfiles "$MIMIJOB_EXPECTED_APPLICATION_PROFILES" \
  --argjson jobFitAssessments "$MIMIJOB_EXPECTED_JOB_FIT_ASSESSMENTS" \
  '{format:"mimijob-initial-import/v1", appliedAt:$appliedAt, archiveSha256:$archiveSha256,
    sourceDataDbSha256:$sourceDataDbSha256, rollbackPath:$rollbackPath,
    expectedCounts:{users:$users, jobPosts:$jobPosts, profileSettings:$profileSettings,
      applicationProfiles:$applicationProfiles, jobFitAssessments:$jobFitAssessments}}' >"$marker_tmp"
chown root:root "$marker_tmp"
chmod 0600 "$marker_tmp"
mv "$marker_tmp" "$MARKER"
marker_tmp=""
marker_installed=true
/opt/infra/mimijob/check-initial-data.sh

success=true
rm -rf "$IMPORT_ROOT"
trap - EXIT
printf 'Mimijob initial data promoted atomically, verified across restart, and pre-import rollback retained at %s.\n' "$ROLLBACK_PATH"

#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "$ROOT/initial-data.conf"
ARCHIVE="${1:-}"
[[ -n "$ARCHIVE" ]] || { echo "Usage: validate-initial-data.sh <snapshot.tar.gz>" >&2; exit 2; }
ARCHIVE="$(cd "$(dirname "$ARCHIVE")" && pwd -P)/$(basename "$ARCHIVE")"
MANIFEST="$ARCHIVE.manifest.json"
CHECKSUM="$ARCHIVE.sha256"

fail() { printf 'initial data validation failed: %s\n' "$*" >&2; exit 1; }
sha256_file() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}';
  else shasum -a 256 "$1" | awk '{print $1}'; fi
}
for command in tar jq python3; do command -v "$command" >/dev/null 2>&1 || fail "$command is required"; done
for file in "$ARCHIVE" "$MANIFEST" "$CHECKSUM"; do
  [[ -f "$file" && ! -L "$file" ]] || fail "missing or unsafe artifact: $file"
done
[[ "$(basename "$ARCHIVE")" == "$MIMIJOB_INITIAL_SNAPSHOT" ]] || fail "unexpected snapshot filename"
[[ "$(sha256_file "$ARCHIVE")" == "$MIMIJOB_INITIAL_ARCHIVE_SHA256" ]] || fail "archive digest differs from the pinned snapshot"
[[ "$(sha256_file "$MANIFEST")" == "$MIMIJOB_INITIAL_MANIFEST_SHA256" ]] || fail "external manifest digest differs from the pinned snapshot"
[[ "$(wc -l <"$CHECKSUM" | tr -d ' ')" == 2 ]] || fail "checksum file must contain exactly two entries"
grep -Fxq "$MIMIJOB_INITIAL_ARCHIVE_SHA256  $(basename "$ARCHIVE")" "$CHECKSUM" || fail "archive checksum entry is missing"
grep -Fxq "$MIMIJOB_INITIAL_MANIFEST_SHA256  $(basename "$MANIFEST")" "$CHECKSUM" || fail "manifest checksum entry is missing"

while IFS= read -r entry; do
  [[ -n "$entry" ]] || fail "empty archive member"
  [[ "$entry" != /* ]] || fail "absolute archive member"
  case "/$entry/" in *'/../'*|*'/./'*) fail "unsafe archive member: $entry" ;; esac
  case "$entry" in
    ._mimijob-pocketbase-snapshot|*/._*) continue ;;
    mimijob-pocketbase-snapshot|mimijob-pocketbase-snapshot/*) ;;
    *) fail "unexpected archive root: $entry" ;;
  esac
done < <(tar -tzf "$ARCHIVE")

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
chmod 700 "$STAGE"
COPYFILE_DISABLE=1 tar --exclude='._*' --exclude='*/._*' -xzf "$ARCHIVE" -C "$STAGE"
SNAPSHOT_ROOT="$STAGE/mimijob-pocketbase-snapshot"
DATA_DIR="$SNAPSHOT_ROOT/pocketbase"
INTERNAL_MANIFEST="$SNAPSHOT_ROOT/manifest.json"
DB="$DATA_DIR/data.db"
[[ -d "$DATA_DIR" && ! -L "$DATA_DIR" && -f "$DB" && ! -L "$DB" ]] || fail "snapshot data layout is incomplete"
[[ -f "$INTERNAL_MANIFEST" && ! -L "$INTERNAL_MANIFEST" ]] || fail "internal manifest is missing"
[[ -z "$(find "$SNAPSHOT_ROOT" -type l -print -quit)" ]] || fail "snapshot contains a symlink"
[[ -z "$(find "$SNAPSHOT_ROOT" ! -type d ! -type f -print -quit)" ]] || fail "snapshot contains a special filesystem object"
cmp -s "$MANIFEST" "$INTERNAL_MANIFEST" || fail "internal and external manifests differ"
jq -e --arg digest "$MIMIJOB_INITIAL_DATA_DB_SHA256" \
  '.format == "mimijob-pocketbase-snapshot/v1" and .dataDbSha256 == $digest and .fileCount == 5 and (.createdAt | type == "string")' \
  "$MANIFEST" >/dev/null || fail "manifest contract differs from the pinned snapshot"
[[ "$(sha256_file "$DB")" == "$MIMIJOB_INITIAL_DATA_DB_SHA256" ]] || fail "data.db digest differs from the pinned snapshot"
[[ "$(find "$DATA_DIR" -type f | wc -l | tr -d ' ')" == "$(jq -r .fileCount "$MANIFEST")" ]] || fail "snapshot file count differs from the manifest"

python3 - "$DB" \
  "$MIMIJOB_EXPECTED_USERS" "$MIMIJOB_EXPECTED_SUPERUSERS" "$MIMIJOB_EXPECTED_JOB_POSTS" \
  "$MIMIJOB_EXPECTED_PROFILE_SETTINGS" "$MIMIJOB_EXPECTED_APPLICATION_PROFILES" \
  "$MIMIJOB_EXPECTED_JOB_FIT_ASSESSMENTS" "$MIMIJOB_EXPECTED_ASSISTANT_PROPOSALS" <<'PY'
import sqlite3
import sys

db = sys.argv[1]
expected = dict(zip(
    ("users", "_superusers", "job_posts", "profile_settings", "application_profiles", "job_fit_assessments", "assistant_proposals"),
    map(int, sys.argv[2:]),
))
connection = sqlite3.connect(db)
try:
    result = connection.execute("PRAGMA quick_check").fetchall()
    if result != [("ok",)]:
        raise SystemExit("SQLite quick_check failed")
    tables = {row[0] for row in connection.execute("SELECT name FROM sqlite_master WHERE type='table'")}
    missing = set(expected) - tables
    if missing:
        raise SystemExit(f"missing expected tables: {sorted(missing)}")
    for table, count in expected.items():
        actual = connection.execute(f'SELECT count(*) FROM "{table}"').fetchone()[0]
        if actual != count:
            raise SystemExit(f"unexpected row count for {table}: {actual} != {count}")
    user_id = connection.execute('SELECT id FROM "users"').fetchone()[0]
    for table in ("job_posts", "profile_settings", "application_profiles", "job_fit_assessments"):
        invalid = connection.execute(f'SELECT count(*) FROM "{table}" WHERE owner IS NULL OR owner != ?', (user_id,)).fetchone()[0]
        if invalid:
            raise SystemExit(f"owner scope validation failed for {table}")
    default_profiles = connection.execute('SELECT count(*) FROM application_profiles WHERE isDefault = 1 AND archived = 0').fetchone()[0]
    if default_profiles != 1:
        raise SystemExit("exactly one active default application profile is required")
    for collection in ("job_posts", "profile_settings", "application_profiles", "job_fit_assessments"):
        rules = connection.execute('SELECT listRule, viewRule FROM _collections WHERE name = ?', (collection,)).fetchone()
        if rules != ("owner = @request.auth.id", "owner = @request.auth.id"):
            raise SystemExit(f"owner-scoped API rules differ for {collection}")
    user_view_rule = connection.execute('SELECT viewRule FROM _collections WHERE name = "users"').fetchone()
    if user_view_rule != ("id = @request.auth.id",):
        raise SystemExit("user API view rule differs")
    dangling_jobs = connection.execute('''
        SELECT count(*) FROM job_posts j LEFT JOIN application_profiles p ON p.id = j.applicationProfile
        WHERE j.applicationProfile != '' AND p.id IS NULL
    ''').fetchone()[0]
    dangling_assessments = connection.execute('''
        SELECT count(*) FROM job_fit_assessments a
        LEFT JOIN job_posts j ON j.id = a.jobPost
        LEFT JOIN application_profiles p ON p.id = a.applicationProfile
        WHERE j.id IS NULL OR p.id IS NULL
    ''').fetchone()[0]
    if dangling_jobs or dangling_assessments:
        raise SystemExit("relationship integrity validation failed")
finally:
    connection.close()
PY

printf 'Pinned Mimijob snapshot valid: checksum, manifest, SQLite integrity, owner scope and expected counts passed.\n'

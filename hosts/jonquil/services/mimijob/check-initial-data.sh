#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "$ROOT/initial-data.conf"
DB="${1:-/var/lib/mimijob/pocketbase/data.db}"
MODE="${2:-certified}"
MARKER=/var/lib/mimijob/initial-import.json

fail() { printf 'initial data check failed: %s\n' "$*" >&2; exit 1; }
[[ "$MODE" == certified || "$MODE" == baseline ]] || fail "mode must be certified or baseline"
[[ -f "$DB" && ! -L "$DB" ]] || fail "PocketBase data.db is missing or unsafe"
command -v python3 >/dev/null 2>&1 || fail "python3 is required"

python3 - "$DB" "$MODE" \
  "$MIMIJOB_EXPECTED_USERS" "$MIMIJOB_EXPECTED_SUPERUSERS" "$MIMIJOB_EXPECTED_JOB_POSTS" \
  "$MIMIJOB_EXPECTED_PROFILE_SETTINGS" "$MIMIJOB_EXPECTED_APPLICATION_PROFILES" \
  "$MIMIJOB_EXPECTED_JOB_FIT_ASSESSMENTS" "$MIMIJOB_EXPECTED_ASSISTANT_PROPOSALS" <<'PY'
import sqlite3
import sys

mode = sys.argv[2]
expected = dict(zip(
    ("users", "_superusers", "job_posts", "profile_settings", "application_profiles", "job_fit_assessments", "assistant_proposals"),
    map(int, sys.argv[3:]),
))
connection = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)
try:
    if connection.execute("PRAGMA quick_check").fetchall() != [("ok",)]:
        raise SystemExit("SQLite quick_check failed")
    actual_counts = {
        table: connection.execute(f'SELECT count(*) FROM "{table}"').fetchone()[0]
        for table in expected
    }
    if mode == "baseline":
        if actual_counts != expected:
            raise SystemExit("initial import row counts differ from the pinned baseline")
    else:
        for table in ("users", "_superusers", "profile_settings"):
            if actual_counts[table] != expected[table]:
                raise SystemExit(f"singleton count differs for {table}")
        if actual_counts["application_profiles"] < 1:
            raise SystemExit("at least one application profile is required")
    user_id = connection.execute('SELECT id FROM "users"').fetchone()[0]
    for table in ("job_posts", "profile_settings", "application_profiles", "job_fit_assessments"):
        invalid = connection.execute(f'SELECT count(*) FROM "{table}" WHERE owner IS NULL OR owner != ?', (user_id,)).fetchone()[0]
        if invalid:
            raise SystemExit(f"owner scope validation failed for {table}")
    default_profiles = connection.execute('SELECT count(*) FROM application_profiles WHERE isDefault = 1 AND archived = 0').fetchone()[0]
    if default_profiles != 1:
        raise SystemExit("default application profile validation failed")
    for collection in ("job_posts", "profile_settings", "application_profiles", "job_fit_assessments"):
        rules = connection.execute('SELECT listRule, viewRule FROM _collections WHERE name = ?', (collection,)).fetchone()
        if rules != ("owner = @request.auth.id", "owner = @request.auth.id"):
            raise SystemExit(f"owner-scoped API rules differ for {collection}")
    if connection.execute('SELECT viewRule FROM _collections WHERE name = "users"').fetchone() != ("id = @request.auth.id",):
        raise SystemExit("user API view rule differs")
    dangling = connection.execute('''
        SELECT
          (SELECT count(*) FROM job_posts j LEFT JOIN application_profiles p ON p.id = j.applicationProfile
           WHERE j.applicationProfile != '' AND p.id IS NULL)
        + (SELECT count(*) FROM job_fit_assessments a
           LEFT JOIN job_posts j ON j.id = a.jobPost
           LEFT JOIN application_profiles p ON p.id = a.applicationProfile
           WHERE j.id IS NULL OR p.id IS NULL)
    ''').fetchone()[0]
    if dangling:
        raise SystemExit("relationship integrity validation failed")
finally:
    connection.close()
PY

if [[ "$MODE" == certified ]]; then
  [[ "$DB" == /var/lib/mimijob/pocketbase/data.db ]] || fail "certified mode requires the canonical database"
  [[ -f "$MARKER" && ! -L "$MARKER" ]] || fail "initial import marker is missing"
  [[ "$(stat -c '%U:%G:%a' "$MARKER")" == root:root:600 ]] || fail "initial import marker permissions differ"
  jq -e \
    --arg archive "$MIMIJOB_INITIAL_ARCHIVE_SHA256" \
    --arg data "$MIMIJOB_INITIAL_DATA_DB_SHA256" \
    --argjson users "$MIMIJOB_EXPECTED_USERS" \
    --argjson jobs "$MIMIJOB_EXPECTED_JOB_POSTS" \
    --argjson foundation "$MIMIJOB_EXPECTED_PROFILE_SETTINGS" \
    --argjson profiles "$MIMIJOB_EXPECTED_APPLICATION_PROFILES" \
    --argjson assessments "$MIMIJOB_EXPECTED_JOB_FIT_ASSESSMENTS" '
    .format == "mimijob-initial-import/v1"
    and .archiveSha256 == $archive
    and .sourceDataDbSha256 == $data
    and (.appliedAt | type == "string")
    and (.rollbackPath | startswith("/var/lib/mimijob/rollbacks/pre-initial-import-"))
    and .expectedCounts == {users:$users, jobPosts:$jobs, profileSettings:$foundation,
      applicationProfiles:$profiles, jobFitAssessments:$assessments}
  ' "$MARKER" >/dev/null || fail "initial import marker contract differs"
  ROLLBACK_PATH="$(jq -r .rollbackPath "$MARKER")"
  [[ -d "$ROLLBACK_PATH/pocketbase" && ! -L "$ROLLBACK_PATH/pocketbase" ]] || fail "retained rollback is missing or unsafe"
  [[ -f "$ROLLBACK_PATH/pocketbase/data.db" && ! -L "$ROLLBACK_PATH/pocketbase/data.db" ]] || fail "rollback data.db is missing or unsafe"
  python3 - "$ROLLBACK_PATH/pocketbase/data.db" <<'PY'
import sqlite3
import sys
connection = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)
try:
    if connection.execute("PRAGMA quick_check").fetchall() != [("ok",)]:
        raise SystemExit("rollback SQLite quick_check failed")
finally:
    connection.close()
PY
fi

printf 'Mimijob initial data check passed without printing personal records.\n'

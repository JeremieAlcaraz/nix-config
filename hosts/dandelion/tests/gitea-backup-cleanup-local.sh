#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLEANUP_SCRIPT="${GITEA_BACKUP_CLEANUP_SCRIPT:-${SCRIPT_DIR}/../scripts/gitea-backup-cleanup-local.sh}"
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

assert_count() {
  local expected="$1"
  local pattern="$2"
  local actual
  actual=$(find "$3" -maxdepth 1 -type f -name "$pattern" | wc -l | tr -d ' ')
  [[ "$actual" == "$expected" ]] || fail "expected $expected files matching $pattern, got $actual"
}

make_pair() {
  local dir="$1"
  local timestamp="$2"
  printf 'archive-%s\n' "$timestamp" >"$dir/gitea_backup_${timestamp}.tar.gz"
  printf 'hash-%s\n' "$timestamp" >"$dir/gitea_backup_${timestamp}.tar.gz.sha256"
}

retention_dir="$TMP_ROOT/retention"
mkdir -p "$retention_dir/gitea_backup_20260719_999999" "$retention_dir/unrelated-dir"
printf 'keep me\n' >"$retention_dir/unrelated.txt"
for minute in 00 01 02 03 04 05 06 07 08 09; do
  make_pair "$retention_dir" "20260719_02${minute}00"
done
printf 'orphan\n' >"$retention_dir/gitea_backup_20260718_010000.tar.gz.sha256"

bash "$CLEANUP_SCRIPT" "$retention_dir" 7

assert_count 7 'gitea_backup_*.tar.gz' "$retention_dir"
assert_count 7 'gitea_backup_*.tar.gz.sha256' "$retention_dir"
[[ -f "$retention_dir/gitea_backup_20260719_020900.tar.gz" ]] || fail 'newest archive was removed'
[[ ! -e "$retention_dir/gitea_backup_20260719_020200.tar.gz" ]] || fail 'old archive was retained'
[[ ! -e "$retention_dir/gitea_backup_20260718_010000.tar.gz.sha256" ]] || fail 'orphan checksum was retained'
[[ ! -e "$retention_dir/gitea_backup_20260719_999999" ]] || fail 'staging directory was retained'
[[ -d "$retention_dir/unrelated-dir" && -f "$retention_dir/unrelated.txt" ]] || fail 'unrelated content was removed'

under_limit_dir="$TMP_ROOT/under-limit"
mkdir -p "$under_limit_dir"
make_pair "$under_limit_dir" 20260719_030000
make_pair "$under_limit_dir" 20260719_040000
bash "$CLEANUP_SCRIPT" "$under_limit_dir" 7
assert_count 2 'gitea_backup_*.tar.gz' "$under_limit_dir"
assert_count 2 'gitea_backup_*.tar.gz.sha256' "$under_limit_dir"

zero_dir="$TMP_ROOT/zero"
mkdir -p "$zero_dir"
make_pair "$zero_dir" 20260719_050000
bash "$CLEANUP_SCRIPT" "$zero_dir" 0
assert_count 0 'gitea_backup_*.tar.gz' "$zero_dir"
assert_count 0 'gitea_backup_*.tar.gz.sha256' "$zero_dir"

empty_dir="$TMP_ROOT/empty"
mkdir -p "$empty_dir"
bash "$CLEANUP_SCRIPT" "$empty_dir" 7

if bash "$CLEANUP_SCRIPT" "$empty_dir" invalid >/dev/null 2>&1; then
  fail 'invalid retention was accepted'
fi

if bash "$CLEANUP_SCRIPT" "$TMP_ROOT/missing" 7 >/dev/null 2>&1; then
  fail 'missing backup directory was accepted'
fi

echo 'PASS: Gitea local backup retention cleanup'

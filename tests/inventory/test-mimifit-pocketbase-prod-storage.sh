#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/hosts/lotus/services/garage/ensure-mimifit-pocketbase-prod.sh"
FAIL_PREFIX="MimiFit PocketBase production storage test failed"
fail() { echo "$FAIL_PREFIX: $*" >&2; exit 1; }

[[ -x "$SCRIPT" ]] || fail "production ensure script is not executable"
bash -n "$SCRIPT"

fake_bin="$(mktemp -d)"
trap 'rm -rf "$fake_bin"' EXIT
cat >"$fake_bin/ssh" <<'EOF'
#!/usr/bin/env bash
echo "SSH executed unexpectedly: $*" >&2
exit 97
EOF
chmod +x "$fake_bin/ssh"

plan="$(PATH="$fake_bin:$PATH" "$SCRIPT" dry-run)"
grep -Fq 'Garage host:       root@lotus' <<<"$plan" || fail "lotus host missing from plan"
grep -Fq 'mimifit-pocketbase-files-prod' <<<"$plan" || fail "production bucket missing from plan"
grep -Fq 'mimifit-pocketbase-files-prod-app' <<<"$plan" || fail "scoped key missing from plan"
grep -Fq 'MIMIFIT-POCKETBASE-PROD' <<<"$plan" || fail "confirmation token missing from plan"
grep -Fq 'read + write on mimifit-pocketbase-files-prod only' <<<"$plan" || fail "exclusive permission boundary missing"

if PATH="$fake_bin:$PATH" "$SCRIPT" apply WRONG >/dev/null 2>&1; then
  fail "apply accepted an invalid confirmation"
fi
if PATH="$fake_bin:$PATH" "$SCRIPT" credentials WRONG >/dev/null 2>&1; then
  fail "credential rendering accepted an invalid confirmation"
fi

summary="$(cd "$ROOT" && just --summary)"
grep -qw garage-mimifit-pocketbase-prod <<<"$summary" || fail "missing production Garage just recipe"
grep -qw anemone-mimifit-s3-secrets <<<"$summary" || fail "missing Anemone S3 secret recipe"
grep -qw anemone-mimifit-s3-config <<<"$summary" || fail "missing Anemone S3 settings recipe"

grep -Fq 'bucket allow --read --write' "$SCRIPT" || fail "scoped read/write grant is missing"
! grep -Eq 'bucket allow.*--owner|bucket website|--global' "$SCRIPT" || fail "script contains an overly broad grant"

echo 'MimiFit PocketBase production storage tests: dry-run and mutation guards passed'

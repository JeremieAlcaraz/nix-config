#!/usr/bin/env bash
# Static assertions intentionally match literal shell expressions in the ensure script.
# shellcheck disable=SC2016
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/hosts/lotus/services/garage/ensure-social-media-factory-assets.sh"
RENDERER="$ROOT/hosts/daisy/scripts/garage-render-secrets.sh"
RUNBOOK="$ROOT/hosts/lotus/services/garage/README.md"
BACKUP_RUNBOOK="$ROOT/hosts/lotus/services/garage/backup/README.md"
FAIL_PREFIX="Social Media Factory Garage storage test failed"
fail() { echo "$FAIL_PREFIX: $*" >&2; exit 1; }

[[ -x "$SCRIPT" ]] || fail "ensure script is not executable"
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
grep -Fq 'Garage host:       root@lotus' <<<"$plan" || fail "Lotus host missing from plan"
grep -Fq 'social-media-factory-assets' <<<"$plan" || fail "upload bucket missing from plan"
grep -Fq 'brand (read-only)' <<<"$plan" || fail "Brand read-only boundary missing"
grep -Fq 'social-media-factory-app' <<<"$plan" || fail "application key missing from plan"
grep -Fq 'SMF-GARAGE-APPLY' <<<"$plan" || fail "apply confirmation missing"
grep -Fq 'SMF-GARAGE-CREDENTIALS' <<<"$plan" || fail "credential confirmation missing"
grep -Fq 'SMF-GARAGE-CERTIFY' <<<"$plan" || fail "certification confirmation missing"
grep -Fq '/opt/daisy-apps/garage/data' <<<"$plan" || fail "global backup boundary missing"

for mode in apply credentials certify; do
  if PATH="$fake_bin:$PATH" "$SCRIPT" "$mode" WRONG >/dev/null 2>&1; then
    fail "$mode accepted an invalid confirmation"
  fi
done

summary="$(cd "$ROOT" && just --summary)"
grep -qw garage-social-media-factory <<<"$summary" || fail "Garage just recipe is missing"

grep -Fq 'bucket allow --read --write "$bucket" --key "$key_name"' "$SCRIPT" || fail "own RW grant is missing"
grep -Fq 'bucket deny --write --owner "$brand_bucket" --key "$key_name"' "$SCRIPT" || fail "Brand write/owner deny is missing"
grep -Fq 'bucket allow --read "$brand_bucket" --key "$key_name"' "$SCRIPT" || fail "Brand read grant is missing"
grep -Fq 'key deny --create-bucket "$key_name"' "$SCRIPT" || fail "create-bucket deny is missing"
grep -Fq 'bucket allow --read --write "$bucket" --key "$worker_key_id"' "$SCRIPT" || fail "thumbnail worker grant is missing"
grep -Fq 'aliases="${aliases%,}"' "$SCRIPT" || fail "Garage table alias normalization is missing"
grep -Fq "Can create buckets:[[:space:],]*false" "$SCRIPT" || fail "Garage non-TTY key capability normalization is missing"
! grep -Eq 'bucket allow[^\n]*--owner' "$SCRIPT" || fail "script contains an owner grant"

grep -Fq 'GARAGE_THUMBNAIL_BUCKETS": "memos,twenty,mimifit-media,inspiration,imagia,brand,j12z-assets,social-media-factory-assets"' "$RENDERER" || fail "thumbnail renderer declaration is missing"
grep -Fq 'install -m 600 "$env_tmp" "$OUTPUT_ENV_FILE"' "$SCRIPT" || fail "atomic 0600 credential install is missing"
grep -Fq 'GARAGE_SECRET_ACCESS_KEY=' "$SCRIPT" || fail "runtime secret contract is missing"
! grep -Eq 'echo .*secret_key|printf .*secret_key' "$SCRIPT" || fail "script may print a secret"

grep -Fq -- '--bucket "$GARAGE_BRAND_BUCKET"' "$SCRIPT" || fail "Brand negative certification is missing"
grep -Fq -- '--bucket "$THIRD_BUCKET"' "$SCRIPT" || fail "third-bucket denial certification is missing"
grep -Fq 'shasum -a 256' "$SCRIPT" || fail "checksum certification is missing"
grep -Fq 'set -a' "$SCRIPT" || fail "certification credentials are not exported to AWS CLI"
grep -Fq 'thumbnail_key="_thumbs/${object_key}.webp"' "$SCRIPT" || fail "thumbnail convention is missing"
grep -Fq 'delete-object' "$SCRIPT" || fail "synthetic cleanup is missing"
grep -Fq 'bucket delete --yes social-media-factory-assets' "$RUNBOOK" || fail "guarded rollback command is missing"
grep -Fq 'Continue only when the result is exactly 0' "$RUNBOOK" || fail "empty-bucket rollback gate is missing"
grep -Fq 'must not receive a separate Restic job' "$BACKUP_RUNBOOK" || fail "global backup coverage is missing"

echo 'Social Media Factory Garage storage tests: dry-run, ACL, secret, thumbnail and certification guards passed'

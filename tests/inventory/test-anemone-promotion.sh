#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOST="$ROOT/hosts/anemone"
SECRETS_FILE="$HOST/services/mimifit/secrets/mimifit.yaml"
SOPS_VALIDATOR="$ROOT/scripts/secrets/validate-sops-manifest.sh"
fail() { echo "anemone promotion test failed: $*" >&2; exit 1; }

[[ ! -e "$ROOT/hosts/daisy/apps/mimifit" ]] || fail "legacy nested MimiFit directory still exists"
for path in \
  "$HOST/inventory.yaml" "$HOST/README.md" "$HOST/runbook.md" \
  "$HOST/scripts/provision.sh" "$HOST/scripts/apply.sh" "$HOST/scripts/check.sh" \
  "$HOST/scripts/setup-backup.sh" "$HOST/scripts/restore-smoke.sh" \
  "$HOST/scripts/sync-pocketbase-s3-secrets.sh" "$HOST/scripts/configure-pocketbase-s3.sh" \
  "$HOST/services/mimifit/README.md" "$HOST/services/mimifit/release.conf" \
  "$HOST/services/mimifit/pocketbase.service" "$HOST/services/mimifit/check.sh" \
  "$HOST/services/mimifit/assistant-check.sh" "$HOST/services/mimifit/secrets/mimifit.yaml" \
  "$HOST/services/mimifit/backup/config.yaml" "$HOST/services/mimifit/backup/check.sh"; do
  [[ -f "$path" ]] || fail "missing ${path#"$ROOT"/}"
done
for path in "$HOST/scripts/provision.sh" "$HOST/scripts/apply.sh" "$HOST/scripts/check.sh" "$HOST/scripts/setup-backup.sh" "$HOST/scripts/restore-smoke.sh" "$HOST/services/mimifit/check.sh" "$HOST/services/mimifit/assistant-check.sh" "$HOST/services/mimifit/backup/check.sh"; do
  [[ -x "$path" ]] || fail "script is not executable: ${path#"$ROOT"/}"
  bash -n "$path"
done

[[ "$(yq -r '.api_version' "$HOST/inventory.yaml")" == "infra.jeremiealcaraz.com/v1" ]]
[[ "$(yq -r '.metadata.name' "$HOST/inventory.yaml")" == anemone ]]
[[ "$(yq -r '.spec.placement.hypervisor' "$HOST/inventory.yaml")" == daisy ]]
[[ "$(yq -r '.spec.placement.ctid' "$HOST/inventory.yaml")" == 132 ]]
[[ "$(yq -r '.spec.workloads[0].runtime' "$HOST/inventory.yaml")" == native-systemd ]]

summary="$(cd "$ROOT" && just --summary)"
for recipe in anemone-provision anemone-apply anemone-assistant-check anemone-pi-web-stage anemone-pi-web-apply anemone-check anemone-backup-setup anemone-restore-smoke anemone-mimifit-s3-secrets anemone-mimifit-s3-config ts-service-add ts-service-drain; do
  grep -qw "$recipe" <<<"$summary" || fail "missing just recipe $recipe"
done

fake_bin="$(mktemp -d)"; trap 'rm -rf "$fake_bin"' EXIT
for command in ssh tailscale; do
  printf '#!/usr/bin/env bash\nexit 97\n' >"$fake_bin/$command"
  chmod +x "$fake_bin/$command"
done
PATH="$fake_bin:$PATH" "$HOST/scripts/provision.sh" dry-run >/dev/null
PATH="$fake_bin:$PATH" "$HOST/scripts/apply.sh" dry-run >/dev/null
PATH="$fake_bin:$PATH" "$HOST/scripts/setup-backup.sh" dry-run >/dev/null
PATH="$fake_bin:$PATH" "$HOST/scripts/restore-smoke.sh" dry-run >/dev/null

! grep -Fq 'not implemented' "$HOST/scripts/apply.sh" || fail "MimiFit apply contains a placeholder"
grep -Fq '127.0.0.1:8090' "$HOST/services/mimifit/pocketbase.service" || fail "PocketBase is not loopback-only"
grep -Fq 'User=mimifit' "$HOST/services/mimifit/pocketbase.service" || fail "PocketBase dedicated user is missing"
grep -Fq -- '--encryptionEnv=MIMIFIT_POCKETBASE_ENCRYPTION_KEY' "$HOST/services/mimifit/pocketbase.service" || fail "PocketBase encryption is missing"
grep -Fq 'POCKETBASE_VERSION=0.39.9' "$HOST/services/mimifit/release.conf" || fail "PocketBase pin is missing"
[[ "$(yq -r '.spec.backup.required' "$HOST/inventory.yaml")" == true ]]
[[ "$(yq -r '.spec.backup.configured' "$HOST/inventory.yaml")" == true ]]
[[ "$(yq -r '.spec.backup.strategy' "$HOST/inventory.yaml")" == restic ]]

"$SOPS_VALIDATOR" "${INVENTORY_SECRET_VALIDATION_MODE:-decrypt}" "$SECRETS_FILE" \
  .backup.restic_password \
  .pocketbase.encryption_key \
  .pocketbase.s3_endpoint \
  .pocketbase.s3_bucket \
  .pocketbase.s3_access_key_id \
  .pocketbase.s3_secret_access_key >/dev/null || fail "SOPS backup and PocketBase validation failed"
if [[ "${INVENTORY_SECRET_VALIDATION_MODE:-decrypt}" == structural ]]; then
  yq -e 'has("assistant") | not' "$SECRETS_FILE" >/dev/null || fail "legacy assistant secret branch remains"
else
  sops -d "$SECRETS_FILE" | yq -e 'has("assistant") | not' >/dev/null || fail "legacy assistant secret branch remains"
fi

[[ ! -e "$HOST/scripts/apply-assistant.sh" ]]
[[ ! -e "$HOST/scripts/sync-assistant-secrets.sh" ]]
[[ ! -e "$HOST/services/mimifit/assistant-release.conf" ]]
[[ ! -e "$HOST/services/mimifit/mimifit-assistant.service" ]]
grep -Fq '/opt/mimifit/current' "$HOST/runbook.md" || fail "PocketBase rollback is undocumented"
grep -Fq 'svc:mimifit-pocketbase' "$HOST/runbook.md" || fail "private service is undocumented"
printf 'anemone promotion tests: final Pi Web, PocketBase, backup and secret boundaries passed\n'

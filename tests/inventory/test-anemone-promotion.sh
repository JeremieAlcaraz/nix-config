#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOST="$ROOT/hosts/anemone"
SECRETS_FILE="$HOST/services/mimifit/secrets/mimifit.yaml"
SOPS_VALIDATOR="$ROOT/scripts/secrets/validate-sops-manifest.sh"
SOPS_VALIDATOR_TEST="$ROOT/tests/secrets/test-sops-manifest-validation.sh"

fail() { echo "anemone promotion test failed: $*" >&2; exit 1; }

[[ ! -e "$ROOT/hosts/daisy/apps/mimifit" ]] || fail "legacy nested MimiFit directory still exists"

for path in \
  "$HOST/inventory.yaml" \
  "$HOST/README.md" \
  "$HOST/runbook.md" \
  "$HOST/scripts/provision.sh" \
  "$HOST/scripts/apply.sh" \
  "$HOST/scripts/apply-assistant.sh" \
  "$HOST/scripts/sync-assistant-secrets.sh" \
  "$HOST/scripts/diagnose-assistant.sh" \
  "$HOST/scripts/check.sh" \
  "$HOST/scripts/setup-backup.sh" \
  "$HOST/scripts/restore-smoke.sh" \
  "$HOST/scripts/sync-pocketbase-s3-secrets.sh" \
  "$HOST/scripts/configure-pocketbase-s3.sh" \
  "$HOST/scripts/certify-pocketbase-s3.sh" \
  "$HOST/scripts/resume-pocketbase-s3-certification.sh" \
  "$HOST/services/mimifit/README.md" \
  "$HOST/services/mimifit/release.conf" \
  "$HOST/services/mimifit/assistant-release.conf" \
  "$HOST/services/mimifit/pocketbase.service" \
  "$HOST/services/mimifit/mimifit-assistant.service" \
  "$HOST/services/mimifit/assistant-preflight.sh" \
  "$HOST/services/mimifit/check.sh" \
  "$HOST/services/mimifit/assistant-check.sh" \
  "$HOST/services/mimifit/backup/README.md" \
  "$HOST/services/mimifit/backup/config.yaml" \
  "$HOST/services/mimifit/backup/mimifit-restic-backup.env" \
  "$HOST/services/mimifit/backup/check.sh" \
  "$HOST/services/mimifit/backup/prepare-backup-source.py" \
  "$HOST/services/mimifit/backup/prepare-backup-source.sh" \
  "$HOST/services/mimifit/backup/restic-backup.sh" \
  "$HOST/services/mimifit/backup/validate-restored-backup.py" \
  "$HOST/services/mimifit/backup/systemd/mimifit-restic-backup.service" \
  "$HOST/services/mimifit/backup/systemd/mimifit-restic-backup.timer" \
  "$HOST/services/mimifit/secrets/mimifit.yaml"; do
  [[ -f "$path" ]] || fail "missing ${path#$ROOT/}"
done

for path in \
  "$HOST/scripts/provision.sh" \
  "$HOST/scripts/apply.sh" \
  "$HOST/scripts/apply-assistant.sh" \
  "$HOST/scripts/sync-assistant-secrets.sh" \
  "$HOST/scripts/diagnose-assistant.sh" \
  "$HOST/scripts/check.sh" \
  "$HOST/scripts/setup-backup.sh" \
  "$HOST/scripts/restore-smoke.sh" \
  "$HOST/scripts/sync-pocketbase-s3-secrets.sh" \
  "$HOST/scripts/configure-pocketbase-s3.sh" \
  "$HOST/scripts/certify-pocketbase-s3.sh" \
  "$HOST/scripts/resume-pocketbase-s3-certification.sh" \
  "$HOST/services/mimifit/check.sh" \
  "$HOST/services/mimifit/assistant-check.sh" \
  "$HOST/services/mimifit/assistant-preflight.sh" \
  "$HOST/services/mimifit/backup/check.sh" \
  "$HOST/services/mimifit/backup/prepare-backup-source.sh" \
  "$HOST/services/mimifit/backup/restic-backup.sh"; do
  [[ -x "$path" ]] || fail "script is not executable: ${path#$ROOT/}"
  bash -n "$path"
done
for path in \
  "$HOST/services/mimifit/backup/prepare-backup-source.py" \
  "$HOST/services/mimifit/backup/validate-restored-backup.py"; do
  [[ -x "$path" ]] || fail "script is not executable: ${path#$ROOT/}"
  python3 - "$path" <<'PY'
from pathlib import Path
import sys
compile(Path(sys.argv[1]).read_text(), sys.argv[1], "exec")
PY
done
[[ -x "$SOPS_VALIDATOR" ]] || fail "SOPS manifest validator is not executable"
[[ -x "$SOPS_VALIDATOR_TEST" ]] || fail "SOPS manifest validator test is not executable"
bash -n "$SOPS_VALIDATOR"
bash -n "$SOPS_VALIDATOR_TEST"

if find "$HOST/services" -name inventory.yaml -print -quit | grep -q .; then
  fail "service directory contains a nested host inventory"
fi

[[ "$(yq -r '.api_version' "$HOST/inventory.yaml")" == "infra.jeremiealcaraz.com/v1" ]]
[[ "$(yq -r '.metadata.name' "$HOST/inventory.yaml")" == "anemone" ]]
[[ "$(yq -r '.spec.placement.hypervisor' "$HOST/inventory.yaml")" == "daisy" ]]
[[ "$(yq -r '.spec.placement.ctid' "$HOST/inventory.yaml")" == "132" ]]
[[ "$(yq -r '.spec.workloads[0].source' "$HOST/inventory.yaml")" == "services/mimifit" ]]
[[ "$(yq -r '.spec.workloads[0].runtime' "$HOST/inventory.yaml")" == "native-systemd" ]]
[[ "$(yq -r '.spec.notion.page_id' "$HOST/inventory.yaml")" == "3a345368-aa31-8173-a17a-cdbaa97bee3b" ]]

summary="$(cd "$ROOT" && just --summary)"
for recipe in anemone-provision anemone-apply anemone-assistant-secrets anemone-assistant-apply anemone-assistant-build anemone-assistant-check anemone-assistant-diagnose anemone-check anemone-backup-setup anemone-backup-now anemone-restore-smoke anemone-mimifit-s3-secrets anemone-mimifit-s3-config anemone-mimifit-s3-certify anemone-mimifit-s3-certify-resume daisy-mimifit-provision daisy-mimifit-host-check ts-service-add ts-service-drain; do
  grep -qw "$recipe" <<<"$summary" || fail "missing just recipe $recipe"
done

fake_bin="$(mktemp -d)"
trap 'rm -rf "$fake_bin"' EXIT
for command in ssh tailscale; do
  cat > "$fake_bin/$command" <<'EOF'
#!/usr/bin/env bash
echo "remote command executed during dry-run: $0 $*" >&2
exit 97
EOF
  chmod +x "$fake_bin/$command"
done

PATH="$fake_bin:$PATH" "$HOST/scripts/provision.sh" dry-run >/dev/null
PATH="$fake_bin:$PATH" "$HOST/scripts/apply.sh" dry-run >/dev/null
PATH="$fake_bin:$PATH" "$HOST/scripts/apply-assistant.sh" dry-run >/dev/null
PATH="$fake_bin:$PATH" "$HOST/scripts/sync-assistant-secrets.sh" dry-run >/dev/null
PATH="$fake_bin:$PATH" "$HOST/scripts/setup-backup.sh" dry-run >/dev/null
PATH="$fake_bin:$PATH" "$HOST/scripts/restore-smoke.sh" dry-run >/dev/null
PATH="$fake_bin:$PATH" "$HOST/scripts/sync-pocketbase-s3-secrets.sh" dry-run >/dev/null
PATH="$fake_bin:$PATH" "$HOST/scripts/configure-pocketbase-s3.sh" dry-run >/dev/null
PATH="$fake_bin:$PATH" "$HOST/scripts/certify-pocketbase-s3.sh" dry-run >/dev/null
PATH="$fake_bin:$PATH" "$HOST/scripts/resume-pocketbase-s3-certification.sh" dry-run >/dev/null
(
  cd "$ROOT"
  PATH="$fake_bin:$PATH" just anemone-provision >/dev/null
  PATH="$fake_bin:$PATH" just anemone-backup-setup >/dev/null
  PATH="$fake_bin:$PATH" just anemone-restore-smoke >/dev/null
  PATH="$fake_bin:$PATH" just daisy-mimifit-provision >/dev/null
)

! grep -Fq 'not implemented' "$HOST/scripts/apply.sh" || fail "MimiFit apply still contains the placeholder refusal"
grep -Fq '127.0.0.1:8090' "$HOST/services/mimifit/pocketbase.service" || fail "PocketBase service is not loopback-only"
grep -Fq 'User=mimifit-assistant' "$HOST/services/mimifit/mimifit-assistant.service" || fail "assistant service does not use its dedicated user"
grep -Fq 'EnvironmentFile=/etc/mimifit-assistant/assistant.env' "$HOST/services/mimifit/mimifit-assistant.service" || fail "assistant environment file is missing"
grep -Fq '/opt/mimifit-assistant/current/node/bin/node' "$HOST/services/mimifit/mimifit-assistant.service" || fail "assistant does not use its pinned Node.js runtime"
grep -Fq 'MIMIFIT_ASSISTANT_PORT=8091' "$HOST/services/mimifit/assistant-release.conf" || fail "assistant loopback port pin is missing"
grep -Fq 'MIMIFIT_ASSISTANT_NODE_SHA256=41cd79bb' "$HOST/services/mimifit/assistant-release.conf" || fail "assistant Node.js checksum pin is missing"
grep -Fq 'User=mimifit' "$HOST/services/mimifit/pocketbase.service" || fail "PocketBase service does not use the dedicated user"
grep -Fq 'EnvironmentFile=/etc/mimifit/pocketbase-encryption.env' "$HOST/services/mimifit/pocketbase.service" || fail "PocketBase encryption environment is missing"
grep -Fq -- '--encryptionEnv=MIMIFIT_POCKETBASE_ENCRYPTION_KEY' "$HOST/services/mimifit/pocketbase.service" || fail "PocketBase settings encryption flag is missing"
grep -Fq 'POCKETBASE_VERSION=0.39.9' "$HOST/services/mimifit/release.conf" || fail "PocketBase version pin is missing"
grep -Fq 'POCKETBASE_LINUX_AMD64_SHA256=4c5a1a' "$HOST/services/mimifit/release.conf" || fail "PocketBase checksum pin is missing"
grep -Fq 'MIMIFIT_SPARSE_MEDIA_MIGRATION=1785167751_sparse_catalog_media.js' "$HOST/services/mimifit/release.conf" || fail "sparse catalogue/media migration gate is missing"
grep -Fq 'MIMIFIT_ASSISTANT_PROPOSAL_MIGRATION=1785167753_workout_ai_proposals.js' "$HOST/services/mimifit/release.conf" || fail "assistant proposal migration gate is missing"
grep -Fq 'MIMIFIT_ASSISTANT_CATALOG_MIGRATION=1785167754_catalog_ai_proposals.js' "$HOST/services/mimifit/release.conf" || fail "assistant catalogue migration gate is missing"
[[ "$(yq -r '.spec.backup.required' "$HOST/inventory.yaml")" == "true" ]] || fail "backup is not required after runtime deployment"
[[ "$(yq -r '.spec.backup.configured' "$HOST/inventory.yaml")" == "true" ]] || fail "backup is not marked configured"
[[ "$(yq -r '.spec.backup.strategy' "$HOST/inventory.yaml")" == "restic" ]] || fail "backup strategy is not Restic"
[[ "$(yq -r '.retention.keep_daily' "$HOST/services/mimifit/backup/config.yaml")" == "7" ]] || fail "daily retention is not 7"
[[ "$(yq -r '.retention.keep_weekly' "$HOST/services/mimifit/backup/config.yaml")" == "4" ]] || fail "weekly retention is not 4"
"$SOPS_VALIDATOR_TEST" >/dev/null
"$SOPS_VALIDATOR" "${INVENTORY_SECRET_VALIDATION_MODE:-decrypt}" "$SECRETS_FILE" \
  .backup.restic_password \
  .pocketbase.encryption_key \
  .pocketbase.s3_endpoint \
  .pocketbase.s3_bucket \
  .pocketbase.s3_access_key_id \
  .pocketbase.s3_secret_access_key \
  .assistant.openai_api_key \
  >/dev/null || fail "SOPS backup and PocketBase secret validation failed"

if rg -n 'hosts/daisy/apps/mimifit|daisy/apps/mimifit' \
  "$ROOT/justfile" "$ROOT/hosts/anemone" "$ROOT/hosts/daisy/inventory.yaml" "$ROOT/hosts/daisy/apps/README.md" >/dev/null; then
  fail "active declarations still reference the legacy MimiFit path"
fi

grep -Fq 'Docker, Podman, containerd' "$HOST/README.md" || fail "OCI runtime boundary is not documented"
grep -Fq '/opt/mimifit/current' "$HOST/runbook.md" || fail "release symlink rollback is not documented"
grep -Fq 'anemone-restore-smoke' "$HOST/runbook.md" || fail "isolated restore operation is not documented"
grep -Fq 'fresh successful snapshot ID' "$HOST/runbook.md" || fail "pre-upgrade backup gate is not documented"
grep -Fq 'svc:mimifit-pocketbase' "$HOST/runbook.md" || fail "private Tailscale service is not documented"
grep -Fq 'ts-service-drain' "$HOST/runbook.md" || fail "targeted Tailscale rollback is not documented"

printf 'anemone promotion tests: host layout, aliases and dry-run isolation passed\n'

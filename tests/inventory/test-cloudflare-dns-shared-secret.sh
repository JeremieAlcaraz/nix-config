#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
COMMON="$ROOT/secrets/common.yaml"
CAMELLIA_SECRET="$ROOT/hosts/camellia/secrets/camellia.yaml"
CAMELLIA_APPLY="$ROOT/hosts/camellia/scripts/apply.sh"
MIMOSA_SURREALIST="$ROOT/hosts/mimosa/services/j12zdotcom/surrealist-web.nix"
SECRET_KEY='jeremiealcaraz_dns_api_token'

bash -n "$CAMELLIA_APPLY"

grep -Fq 'cloudflare:' "$COMMON"
grep -Fq "${SECRET_KEY}: ENC[" "$COMMON"
if grep -Fq 'cloudflare_env:' "$CAMELLIA_SECRET"; then
  echo "Camellia still owns a host-local Cloudflare DNS credential" >&2
  exit 1
fi

# shellcheck disable=SC2016 # Assert the literal shell fallback expression.
grep -Fq 'COMMON_SECRETS_FILE="${CAMELLIA_COMMON_SECRETS_FILE:-${ROOT_DIR}/secrets/common.yaml}"' "$CAMELLIA_APPLY"
grep -Fq "'[\"cloudflare\"][\"${SECRET_KEY}\"]' \"\$COMMON_SECRETS_FILE\"" "$CAMELLIA_APPLY"
if grep -Fq "'[\"camellia\"][\"cloudflare_env\"]'" "$CAMELLIA_APPLY"; then
  echo "Camellia apply still reads the retired host-local Cloudflare credential" >&2
  exit 1
fi

grep -Fq 'commonSecretFile = ../../../../secrets/common.yaml;' "$MIMOSA_SURREALIST"
grep -Fq '"cloudflare/jeremiealcaraz_dns_api_token" = {' "$MIMOSA_SURREALIST"
grep -Fq 'sopsFile = commonSecretFile;' "$MIMOSA_SURREALIST"
grep -Fq 'mode = "0400";' "$MIMOSA_SURREALIST"

secret_manifests="$({
  find "$ROOT/hosts" "$ROOT/secrets" -type f -name '*.yaml' -print0 \
    | xargs -0 grep -l "${SECRET_KEY}:" \
    | sort
} || true)"
secret_manifest_count="$(printf '%s\n' "$secret_manifests" | grep -c . || true)"
if [[ "$secret_manifest_count" != 1 || "$secret_manifests" != "$COMMON" ]]; then
  printf 'expected exactly one encrypted manifest to own %s, found:\n%s\n' \
    "$SECRET_KEY" "$secret_manifests" >&2
  exit 1
fi

printf 'Shared Cloudflare DNS secret contract tests passed\n'

#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ARCHITECTURE="$ROOT/hosts/mimosa/services/j12zdotcom/surrealist-web.md"
README="$ROOT/hosts/mimosa/services/j12zdotcom/README.md"
RUNBOOK="$ROOT/hosts/mimosa/runbook.md"
QUERIES="$ROOT/hosts/mimosa/services/j12zdotcom/surrealist-queries.md"
ENDPOINT_SMOKE="$ROOT/hosts/mimosa/services/j12zdotcom/scripts/surrealist-endpoint-smoke.sh"
ROUNDTRIP_SMOKE="$ROOT/hosts/mimosa/services/j12zdotcom/scripts/surrealist-import-export-smoke.sh"

for file in "$ARCHITECTURE" "$README" "$RUNBOOK" "$QUERIES" "$ENDPOINT_SMOKE" "$ROUNDTRIP_SMOKE"; do
  test -f "$file"
done

bash -n "$ENDPOINT_SMOKE" "$ROUNDTRIP_SMOKE"

grep -Fq 'Validation fonctionnelle et sécurité — infra#677' "$ARCHITECTURE"
grep -Fq '| Query | validé |' "$ARCHITECTURE"
grep -Fq '| Explorer | validé |' "$ARCHITECTURE"
grep -Fq '| Designer | validé |' "$ARCHITECTURE"
grep -Fq '| GraphQL | non configuré, documenté |' "$ARCHITECTURE"
grep -Fq '| Import production | refus attendu |' "$ARCHITECTURE"
grep -Fq '| Fallback Desktop | validé |' "$ARCHITECTURE"
grep -Fq 'infra#675, infra#676 et infra#677' "$ARCHITECTURE"

for document in "$ARCHITECTURE" "$README" "$RUNBOOK" "$QUERIES"; do
  if grep -Eqi '\bVIEWER\b' "$document"; then
    echo "historical VIEWER role remains in $document" >&2
    exit 1
  fi
done

grep -Fq 'surrealist-endpoint-smoke.sh' "$README"
grep -Fq 'surrealist-import-export-smoke.sh' "$README"
grep -Fq 'surrealist-queries.md' "$README"
grep -Fq 'Fallback Surrealist Desktop' "$RUNBOOK"
grep -Fq '### Rollback du studio' "$RUNBOOK"
grep -Fq 'switch-to-configuration' "$RUNBOOK"
grep -Fq 'restauration SurrealDB reste la procédure Restic séparée' "$RUNBOOK"

grep -Fq 'SELECT emailVerified, count() AS users' "$QUERIES"
grep -Fq "time::format(createdAt, '%Y-%m')" "$QUERIES"
grep -Fq '<-purchased<-user AS buyer_ids' "$QUERIES"
grep -Fq 'signifie acceptation par le fournisseur' "$QUERIES"
if grep -Eq 'SELECT[[:space:]]+\*[[:space:]]+FROM[[:space:]]+(user|order|session|account)\b' "$QUERIES"; then
  echo 'query cookbook contains an unrestricted PII-table query' >&2
  exit 1
fi

for route in /health /version /graphql /export /import /signin /rpc; do
  grep -Fq "$route" "$ENDPOINT_SMOKE"
done
grep -Fq 'strict-transport-security' "$ENDPOINT_SMOKE"
grep -Fq 'x-robots-tag' "$ENDPOINT_SMOKE"
grep -Fq 'dns.google/resolve' "$ENDPOINT_SMOKE"

if grep -Eq 'surrealist\.jeremiealcaraz\.com|j12z-surrealdb|SURREAL_NAMESPACE=prod|SURREAL_DATABASE=j12z' "$ROUNDTRIP_SMOKE"; then
  echo 'synthetic import/export smoke references production' >&2
  exit 1
fi
grep -Fq 'memory' "$ROUNDTRIP_SMOKE"
grep -Fq -- '--only' "$ROUNDTRIP_SMOKE"
grep -Fq -- '--tables issue_677_smoke' "$ROUNDTRIP_SMOKE"
grep -Fq 'issue_677_unrelated' "$ROUNDTRIP_SMOKE"
grep -Fq 'OPTION IMPORT' "$ROUNDTRIP_SMOKE"
if grep -Eq -- '--(pass|password)[=[:space:]]' "$ROUNDTRIP_SMOKE"; then
  echo 'synthetic smoke places a password in process arguments' >&2
  exit 1
fi

printf 'Mimosa Surrealist operations contract tests passed\n'

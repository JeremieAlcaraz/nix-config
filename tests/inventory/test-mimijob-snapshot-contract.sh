#!/usr/bin/env bash
# Private artifact certification: never part of repository-only offline CI.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVICE="$ROOT/hosts/jonquil/services/mimijob"
SNAPSHOT="${1:?usage: test-mimijob-snapshot-contract.sh /absolute/path/to/snapshot.tar.gz}"
fail() { echo "MimiJob snapshot contract failed: $*" >&2; exit 1; }
[[ "$SNAPSHOT" == /* ]] || fail "expected an explicit absolute snapshot path"
"$SERVICE/validate-initial-data.sh" "$SNAPSHOT" >/dev/null
"$SERVICE/import-initial-data.sh" dry-run '' "$SNAPSHOT" >/dev/null
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
for suffix in '' .manifest.json .sha256; do cp "$SNAPSHOT$suffix" "$TMP/$(basename "$SNAPSHOT")$suffix"; done
printf 'corruption' >>"$TMP/$(basename "$SNAPSHOT")"
if "$SERVICE/validate-initial-data.sh" "$TMP/$(basename "$SNAPSHOT")" >/dev/null 2>&1; then fail "corrupted archive was accepted"; fi
cp "$SNAPSHOT" "$TMP/$(basename "$SNAPSHOT")"
printf '\n' >>"$TMP/$(basename "$SNAPSHOT").manifest.json"
if "$SERVICE/validate-initial-data.sh" "$TMP/$(basename "$SNAPSHOT")" >/dev/null 2>&1; then fail "modified manifest was accepted"; fi
printf 'MimiJob private snapshot certification passed\n'

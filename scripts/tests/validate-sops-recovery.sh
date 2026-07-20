#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VALIDATOR="${SCRIPT_DIR}/../validate-sops-recovery.sh"
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

FIXTURE="$TMP_ROOT/fixture"
mkdir -p "$FIXTURE/secrets/test"
age-keygen -o "$TMP_ROOT/key.txt" >/dev/null 2>"$TMP_ROOT/keygen.log"
chmod 600 "$TMP_ROOT/key.txt"
recipient="$(age-keygen -y "$TMP_ROOT/key.txt")"
cat >"$FIXTURE/.sops.yaml" <<EOF
creation_rules:
  - path_regex: secrets/.*\\.yaml$
    key_groups:
      - age:
          - &shared $recipient
EOF
printf 'example: recovery-test\n' >"$TMP_ROOT/plain.yaml"
sops --config /dev/null --encrypt --age "$recipient" --input-type yaml --output-type yaml \
  "$TMP_ROOT/plain.yaml" >"$FIXTURE/secrets/test/test.yaml"

output="$(bash "$VALIDATOR" --root "$FIXTURE" --key-file "$TMP_ROOT/key.txt" --expected-count 1)"
grep -q 'decrypted 1/1 files' <<<"$output" || fail 'successful validation summary missing'
grep -q 'recovery-test' <<<"$output" && fail 'plaintext secret appeared in output'

age-keygen -o "$TMP_ROOT/wrong-key.txt" >/dev/null 2>"$TMP_ROOT/wrong-keygen.log"
chmod 600 "$TMP_ROOT/wrong-key.txt"
if bash "$VALIDATOR" --root "$FIXTURE" --key-file "$TMP_ROOT/wrong-key.txt" --expected-count 1 >/dev/null 2>&1; then
  fail 'wrong age identity was accepted'
fi

chmod 644 "$TMP_ROOT/key.txt"
if bash "$VALIDATOR" --root "$FIXTURE" --key-file "$TMP_ROOT/key.txt" --expected-count 1 >/dev/null 2>&1; then
  fail 'insecure key permissions were accepted'
fi
chmod 600 "$TMP_ROOT/key.txt"

if bash "$VALIDATOR" --root "$FIXTURE" --key-file "$TMP_ROOT/key.txt" --expected-count 2 >/dev/null 2>&1; then
  fail 'incorrect inventory count was accepted'
fi

[[ ! -e "$FIXTURE/recovery-test" ]] || fail 'unexpected plaintext artifact created'
echo 'PASS: isolated SOPS recovery validator tests'

#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PACKAGE="$ROOT/hosts/mimosa/services/j12zdotcom/surrealist-web-package.nix"
OUTPUTS="$ROOT/nix/outputs.nix"
ARCHITECTURE="$ROOT/hosts/mimosa/services/j12zdotcom/surrealist-web.md"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

[[ -f "$PACKAGE" ]] || fail "missing Surrealist Web package"

grep -Fq 'version = "3.9.9";' "$PACKAGE" || fail "Surrealist version is not pinned"
grep -Fq 'revision = "859d17973fb223b0200d7798a39cb55bb40cc737";' "$PACKAGE" || fail "upstream revision is not pinned"
grep -Fq 'sha256-zKeyKsk3WJy9PLUL0R7r+/YGLXEfxE8lboHzsDJaJFw=' "$PACKAGE" || fail "source archive hash is not pinned"
grep -Fq 'bun-linux-x64-baseline.zip' "$PACKAGE" || fail "CPU-compatible Bun baseline is not pinned"
grep -Fq 'sha256-HUiuP0ZJ0oGxTv1yPkm2mkTl2pqNc0HWEaPqWOxHjsE=' "$PACKAGE" || fail "Bun binary hash is not pinned"
grep -Fq 'bun install --frozen-lockfile' "$PACKAGE" || fail "bun.lock is not enforced"
grep -Fq 'outputHashMode = "recursive";' "$PACKAGE" || fail "dependency closure is not fixed-output"
grep -Fq 'sha256-Y2uvoujiKTyYKBpsk1mPk8QNdsbnZbeqfM24xfFHKfM=' "$PACKAGE" || fail "dependency closure hash is not pinned"
grep -Fq 'new Date(1785519422 * 1000)' "$PACKAGE" || fail "embedded build date is not pinned to the upstream commit"
if grep -Fq 'fakeHash' "$PACKAGE"; then
  fail "dependency closure still uses a fake hash"
fi
grep -Fq 'test -s "$out/index.html"' "$PACKAGE" || fail "built SPA is not checked"
grep -Fq 'gzip -dc "$wasm" > "$wasm.raw"' "$PACKAGE" || fail "gzip-compressed WASM assets are not normalized"
grep -Fq 'test "$magic" = "0061736d"' "$PACKAGE" || fail "WASM magic bytes are not enforced"
grep -Fq 'old_name="$(basename "$wasm")"' "$PACKAGE" || fail "WASM source filename is not captured"
grep -Fq -- '-raw.wasm' "$PACKAGE" || fail "normalized WASM assets do not receive a cache-busting filename"
grep -Fq 'substituteInPlace "$reference" --replace-fail "$old_name" "$new_name"' "$PACKAGE" || fail "generated WASM references are not rewritten"
grep -Fq 'license = pkgs.lib.licenses.mit;' "$PACKAGE" || fail "MIT license metadata is missing"

grep -Fq 'packages.${system}.surrealist-web' "$OUTPUTS" || fail "flake package output is missing"
grep -Fq 'surrealist-web-package.nix' "$OUTPUTS" || fail "flake output does not import the package"

grep -Fq 'surrealist-v3.9.9' "$ARCHITECTURE" || fail "architecture does not document the pinned tag"
grep -Fq '859d17973fb223b0200d7798a39cb55bb40cc737' "$ARCHITECTURE" || fail "architecture does not document the pinned revision"

if grep -Eiq '(password|token|secret)[[:space:]]*=' "$PACKAGE"; then
  fail "package appears to embed a credential"
fi

if grep -Eq 'services\.caddy|tailscale|cloudflare|sops\.secrets' "$PACKAGE"; then
  fail "packaging story must not configure publication or secrets"
fi

echo "PASS: Mimosa Surrealist Web package contract"

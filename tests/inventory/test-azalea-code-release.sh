#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/hosts/azalea/services/content/content-code-release-activate.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/app/bin/releases"
printf '#!/usr/bin/env bash\necho old\n' > "$TMP/app/bin/old"
printf '#!/usr/bin/env bash\necho "new-version"\n' > "$TMP/new"
printf '#!/usr/bin/env bash\nexit 0\n' > "$TMP/bin/systemctl"
cat > "$TMP/bin/curl" <<'CURL'
#!/usr/bin/env bash
if printf '%s\n' "$*" | grep -Fq '/api/kiwi/tree'; then
  printf '{}\n'
else
  printf '<div id="root"></div>\n'
fi
CURL
chmod +x "$TMP/app/bin/old" "$TMP/new" "$TMP/bin/systemctl" "$TMP/bin/curl"
ln -s "$TMP/app/bin/old" "$TMP/app/bin/kiwifs"

PATH="$TMP/bin:$PATH" CONTENT_APP_DIR="$TMP/app" "$SCRIPT" \
  --version new-version \
  --commit 0123456789012345678901234567890123456789 \
  --sha256 "$(shasum -a 256 "$TMP/new" | awk '{print $1}')" \
  --binary "$TMP/new" >/dev/null

test "$(readlink -f "$TMP/app/bin/kiwifs")" = "$(readlink -f "$TMP/app/bin/releases/new-version")"
test -f "$TMP/app/bin/kiwifs-active-release.json"
grep -Fq 'new-version' "$TMP/app/bin/kiwifs-active-release.json"

echo 'Azalea code release tests: checksum, version, atomic activation and metadata passed'

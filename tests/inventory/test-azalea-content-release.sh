#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/hosts/azalea/services/content/content-pull-publish.sh"
ROLLBACK="$ROOT/hosts/azalea/services/content/content-publish-rollback.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/bin" "$TMP/source"
printf '#!/usr/bin/env bash\nexit 0\n' > "$TMP/bin/just"
printf '#!/usr/bin/env bash\nexit 0\n' > "$TMP/bin/systemctl"
printf '#!/usr/bin/env bash\nexit 0\n' > "$TMP/bin/curl"
chmod +x "$TMP/bin/just" "$TMP/bin/systemctl" "$TMP/bin/curl"

git init --quiet --bare "$TMP/remote.git"
git init --quiet -b main "$TMP/author"
git -C "$TMP/author" config user.email test@example.invalid
git -C "$TMP/author" config user.name test
author="$TMP/author"
mkdir -p "$author/content/.kiwi" "$author/scripts"
printf '%s\n' '# KiwiFS content' > "$author/index.md"
printf '%s\n' 'name = "ProbeContent"' > "$author/content/.kiwi/config.toml"
cat > "$author/.kiwiignore" <<'IGNORE'
justfile
scripts/
IGNORE
printf '%s\n' 'first' > "$author/content/probe.md"
printf '%s\n' 'must not ship' > "$author/scripts/internal.sh"
printf '%s\n' 'all:' > "$author/justfile"
git -C "$author" add .
git -C "$author" commit --quiet -m first
git -C "$author" remote add origin "$TMP/remote.git"
git -C "$author" push --quiet -u origin main
first="$(git -C "$author" rev-parse HEAD)"

run_publish() {
  PATH="$TMP/bin:$PATH" \
  CONTENT_REPO_URL="file://$TMP/remote.git" \
  CONTENT_APP_DIR="$TMP/app" \
  CONTENT_CHECKOUT_DIR="$TMP/app/knowledge" \
  CONTENT_RELEASES_DIR="$TMP/app/releases" \
  CONTENT_RESTART_SERVICE=1 \
  "$SCRIPT" --commit "$1"
}

run_publish "$first" >/dev/null
test -L "$TMP/app/serve-root"
test "$(readlink -f "$TMP/app/serve-root")" = "$(readlink -f "$TMP/app/releases/$first")"
grep -Fq first "$TMP/app/serve-root/probe.md"
test ! -e "$TMP/app/serve-root/justfile"
grep -Fq 'ProbeContent' "$TMP/app/serve-root/.kiwi/config.toml"
test -f "$TMP/app/releases/$first.manifest.json"

echo second > "$author/content/probe.md"
git -C "$author" add content/probe.md
git -C "$author" commit --quiet -m second
git -C "$author" push --quiet origin main
second="$(git -C "$author" rev-parse HEAD)"
run_publish "$second" >/dev/null
test "$(readlink -f "$TMP/app/serve-root")" = "$(readlink -f "$TMP/app/releases/$second")"
test "$(readlink -f "$TMP/app/serve-root-previous")" = "$(readlink -f "$TMP/app/releases/$first")"
grep -Fq second "$TMP/app/serve-root/probe.md"

PATH="$TMP/bin:$PATH" CONTENT_APP_DIR="$TMP/app" CONTENT_SERVICE_NAME=content.service "$ROLLBACK" >/dev/null
test "$(readlink -f "$TMP/app/serve-root")" = "$(readlink -f "$TMP/app/releases/$first")"
grep -Fq first "$TMP/app/serve-root/probe.md"

app_apply="$ROOT/hosts/daisy/scripts/app-apply.sh"
grep -Fq -- "--exclude 'serve-root'" "$app_apply"
grep -Fq -- "--exclude 'serve-root-previous'" "$app_apply"
grep -Fq -- "--exclude 'serve-root-releases/'" "$app_apply"

printf 'Azalea content release tests: exact commit, filtered manifest, atomic swap and rollback passed\n'

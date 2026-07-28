#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
VALIDATOR="$ROOT/hosts/dandelion/services/gitea/validate-restored-backup.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"

cat >"$TMP/bin/pg_restore" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ " $* " == *" --list "* || " $* " == *" --exit-on-error "* ]]
EOF
cat >"$TMP/bin/dropdb" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat >"$TMP/bin/createdb" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1" == dandelion_cert_* ]]
EOF
cat >"$TMP/bin/psql" <<'EOF'
#!/usr/bin/env bash
printf '147\n'
EOF
cat >"$TMP/bin/runuser" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1" == -u && "$2" == postgres && "$3" == -- ]]
shift 3
exec "$@"
EOF
cat >"$TMP/bin/install-fixture" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
src="${@: -2:1}"
dst="${@: -1}"
cp "$src" "$dst"
chmod 0400 "$dst"
EOF
chmod +x "$TMP/bin"/*

make_restore() {
  local target="$1"
  mkdir -p "$target/var/lib/gitea/repositories/owner/repo.git" "$target/var/lib/gitea/data" "$target/var/backups/gitea-restic/current/database"
  printf 'repository data\n' >"$target/var/lib/gitea/repositories/owner/repo.git/HEAD"
  printf 'app data\n' >"$target/var/lib/gitea/data/attachment"
  printf 'fake pg dump\n' >"$target/var/backups/gitea-restic/current/database/gitea.dump"
  printf 'manifest\n' >"$target/var/backups/gitea-restic/current/manifest.txt"
}

restore="$TMP/valid"
make_restore "$restore"
PATH="$TMP/bin:$PATH" INSTALL_BIN="$TMP/bin/install-fixture" "$VALIDATOR" "$restore" dandelion_cert_fixture >"$TMP/result"
grep -Fxq status=ok "$TMP/result"
grep -Fxq restore_repository_count=1 "$TMP/result"
grep -Fxq database_restore_tables=147 "$TMP/result"

if PATH="$TMP/bin:$PATH" INSTALL_BIN="$TMP/bin/install-fixture" "$VALIDATOR" "$restore" gitea >/dev/null 2>&1; then
  echo "unsafe database name was accepted" >&2
  exit 1
fi

rm -f "$restore/var/backups/gitea-restic/current/database/gitea.dump"
if PATH="$TMP/bin:$PATH" INSTALL_BIN="$TMP/bin/install-fixture" "$VALIDATOR" "$restore" dandelion_cert_missing >/dev/null 2>&1; then
  echo "missing database dump was accepted" >&2
  exit 1
fi

printf 'Dandelion restored-backup validator tests passed\n'

#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BACKUP_DIR="$ROOT/hosts/primrose/services/cal-worker/backup"
PREPARE="$ROOT/hosts/primrose/services/cal-worker/prepare-backup-source.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Declaration coherence.
grep -Fxq 'repository: rclone:gdrive_capsule:cal-worker' "$BACKUP_DIR/config.yaml"
grep -Fxq 'source: /opt/daisy-apps/cal-worker/backup-source' "$BACKUP_DIR/config.yaml"
grep -Fq 'schedule: "*-*-* 04:10:00"' "$BACKUP_DIR/config.yaml"
grep -Fq 'pre_backup: /opt/daisy-apps/cal-worker/prepare-backup-source.sh' "$BACKUP_DIR/config.yaml"
grep -Fq 'rclone:gdrive_capsule:cal-worker' "$BACKUP_DIR/README.md"

# The generic Restic convergence path must preserve the nested consistency hook.
setup_plan="$("$ROOT/ops/proxmox/lxc-app-host/restic-setup.sh" --host primrose --workload cal-worker dry-run)"
grep -Fq 'pre-backup:    /opt/daisy-apps/cal-worker/prepare-backup-source.sh' <<<"$setup_plan"

# The declared schedule must not collide with the other gdrive_capsule apps.
for config in "$ROOT"/hosts/*/services/*/backup/config.yaml; do
  [[ "$config" == "$BACKUP_DIR/config.yaml" ]] && continue
  grep -q 'gdrive_capsule' "$config" || continue
  other="$(rg -o "schedule: .([*-]+ [0-9:]+)" -r '$1' "$config" | head -1)"
  [[ "$other" != "*-*-* 04:10:00" ]] || { echo "schedule collision with $config" >&2; exit 1; }
done

# The prepare script must produce a consistent, quick-checked SQLite copy.
mkdir -p "$TMP/state" "$TMP/dest" "$TMP/bin"
python3 - "$TMP/state/cal-worker.sqlite3" <<'PY'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.execute("CREATE TABLE sync_state (id INTEGER PRIMARY KEY, token TEXT)")
c.execute("INSERT INTO sync_state(token) VALUES ('fixture-token')")
c.commit(); c.close()
PY
cat >"$TMP/bin/runuser" <<'EOF'
#!/usr/bin/env bash
shift 3 # -u user --
exec "$@"
EOF
cat >"$TMP/bin/install" <<'EOF'
#!/usr/bin/env bash
args=()
skip=0
for a in "$@"; do
  if [[ $skip == 1 ]]; then skip=0; continue; fi
  case "$a" in
    -o|-g) skip=1 ;;
    *) args+=("$a") ;;
  esac
done
exec /usr/bin/install "${args[@]}"
EOF
cat >"$TMP/bin/chown" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$TMP/bin/runuser" "$TMP/bin/install" "$TMP/bin/chown"

sed -e "s#^STATE=.*#STATE=$TMP/state/cal-worker.sqlite3#" \
    -e "s#^DEST=.*#DEST=$TMP/dest#" \
    "$PREPARE" >"$TMP/prepare.sh"
chmod +x "$TMP/prepare.sh"
PATH="$TMP/bin:$PATH" "$TMP/prepare.sh"

[[ -s "$TMP/dest/cal-worker.sqlite3" ]]
python3 - "$TMP/dest/cal-worker.sqlite3" <<'PY'
import sqlite3, sys
c = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro&immutable=1", uri=True)
assert c.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
assert c.execute("SELECT token FROM sync_state").fetchone()[0] == "fixture-token"
c.close()
PY

# A missing live database must fail closed.
if PATH="$TMP/bin:$PATH" STATE="$TMP/absent.sqlite3" bash -c "
  sed -e 's#^STATE=.*#STATE=$TMP/absent.sqlite3#' -e 's#^DEST=.*#DEST=$TMP/dest2#' '$PREPARE' | bash
" >/dev/null 2>&1; then
  echo "expected missing-state failure" >&2
  exit 1
fi
[[ ! -e "$TMP/dest2" ]]

# No secret value may be declared as backed up.
grep -Fq 'cal-worker.env' "$BACKUP_DIR/README.md"
if grep -E 'client_secret|refresh_token|password:' "$BACKUP_DIR/config.yaml"; then
  echo "secret-like key declared in backup config" >&2
  exit 1
fi

echo "primrose backup tests: OK"

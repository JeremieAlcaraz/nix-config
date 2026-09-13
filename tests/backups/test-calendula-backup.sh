#!/usr/bin/env bash
# shellcheck disable=SC2016 # Literal Just recipe fragments are asserted below.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BACKUP_DIR="$ROOT/hosts/calendula/services/mimiremind/backup"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

python3 - "$TMP/live.sqlite" <<'PY'
import sqlite3
import sys

connection = sqlite3.connect(sys.argv[1])
connection.execute("CREATE TABLE reminders (id INTEGER PRIMARY KEY, message TEXT NOT NULL)")
connection.execute("INSERT INTO reminders(message) VALUES (?)", ("fixture reminder",))
connection.commit()
connection.close()
PY

"$BACKUP_DIR/prepare-backup-source.py" \
  --database "$TMP/live.sqlite" \
  --destination "$TMP/staging"

python3 - "$TMP/staging/reminders.sqlite" "$TMP/staging/manifest.json" <<'PY'
import json
import sqlite3
import sys

connection = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)
assert connection.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
assert connection.execute("SELECT message FROM reminders").fetchone()[0] == "fixture reminder"
tables = connection.execute("SELECT count(*) FROM sqlite_master WHERE type = 'table'").fetchone()[0]
connection.close()
manifest = json.load(open(sys.argv[2]))
assert manifest["integrity"] == "ok"
assert manifest["table_count"] == tables
assert "fixture reminder" not in open(sys.argv[2]).read()
PY

[[ "$(stat -f '%Lp' "$TMP/staging/reminders.sqlite" 2>/dev/null || stat -c '%a' "$TMP/staging/reminders.sqlite")" == 600 ]]
[[ "$(stat -f '%Lp' "$TMP/staging/manifest.json" 2>/dev/null || stat -c '%a' "$TMP/staging/manifest.json")" == 600 ]]

grep -Fxq 'repository: rclone:gdrive_crocus:calendula-reminderd' "$BACKUP_DIR/config.yaml"
grep -Fxq 'RESTIC_REPOSITORY=rclone:gdrive_crocus:calendula-reminderd' "$BACKUP_DIR/reminderd-restic-backup.env"
grep -Fxq 'XDG_CACHE_HOME=/root/.cache' "$BACKUP_DIR/reminderd-restic-backup.env"
grep -Fq 'OnCalendar=*-*-* 01:10:00' "$BACKUP_DIR/systemd/reminderd-restic-backup.timer"
grep -Fq 'RandomizedDelaySec=10m' "$BACKUP_DIR/systemd/reminderd-restic-backup.timer"
grep -Fq 'ExecStart=/usr/local/libexec/calendula-restic-backup' "$BACKUP_DIR/systemd/reminderd-restic-backup.service"
grep -Fq 'test "$(systemctl show reminderd-restic-backup.service -p Result --value)" = success' "$ROOT/justfile"
if grep -Fq 'test "$$(systemctl show reminderd-restic-backup.service' "$ROOT/justfile"; then
  echo "invalid escaped remote command substitution in backup recipe" >&2
  exit 1
fi

PATH="$TMP/bin:$PATH"
mkdir -p "$TMP/bin"
cat >"$TMP/bin/tailscale" <<'EOF'
#!/usr/bin/env bash
echo "tailscale must not run during dry-run" >&2
exit 99
EOF
chmod +x "$TMP/bin/tailscale"

setup_output="$(PATH="$PATH" "$ROOT/hosts/calendula/scripts/setup-backup.sh" dry-run)"
grep -Fq 'no SSH connection' <<<"$setup_output"
restore_output="$(PATH="$PATH" "$ROOT/hosts/calendula/scripts/restore-smoke.sh" dry-run)"
grep -Fq 'no SSH connection' <<<"$restore_output"

echo "calendula backup tests: OK"

#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BACKUP_DIR="$ROOT/hosts/carnation/services/matrix-instagram/backup"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p \
  "$TMP/live/bridge/config" \
  "$TMP/live/bridge/registration" \
  "$TMP/live/bridge/data/logs" \
  "$TMP/live/login"
printf 'secret-value\n' >"$TMP/live/bridge/.env"
printf 'documentation only\n' >"$TMP/live/bridge/config/README.md"
printf 'documentation only\n' >"$TMP/live/bridge/registration/README.md"
printf 'bridge: config\n' >"$TMP/live/bridge/data/config.yaml"
printf 'bridge: registration\n' >"$TMP/live/bridge/data/registration.yaml"
printf 'ignored secret log\n' >"$TMP/live/bridge/data/logs/bridge.log"
printf 'ignored wal\n' >"$TMP/live/bridge/data/meta-instagram.db-wal"
printf 'ignored shm\n' >"$TMP/live/bridge/data/meta-instagram.db-shm"
printf '{"access_token":"secret-value","user_id":"@instagram:test"}\n' >"$TMP/live/login/session.json"

python3 - "$TMP/live/bridge/data/meta-instagram.db" <<'PY'
import sqlite3,sys
c=sqlite3.connect(sys.argv[1])
c.execute("CREATE TABLE portal (id INTEGER PRIMARY KEY, room_id TEXT)")
c.execute("INSERT INTO portal(room_id) VALUES (?)", ("!fixture:test",))
c.commit(); c.close()
PY

mkdir -p "$TMP/bin"
cat >"$TMP/bin/nerdctl" <<EOF
#!/usr/bin/env bash
set -euo pipefail
printf '%s %s\n' "\$1" "\$2" >>'$TMP/nerdctl.log'
EOF
chmod +x "$TMP/bin/nerdctl"

"$BACKUP_DIR/prepare-backup-source.py" \
  --bridge "$TMP/live/bridge" \
  --login "$TMP/live/login" \
  --destination "$TMP/staging" \
  --nerdctl "$TMP/bin/nerdctl"

cat >"$TMP/expected-nerdctl.log" <<'EOF'
pause matrix-meta-instagram
unpause matrix-meta-instagram
EOF
cmp "$TMP/expected-nerdctl.log" "$TMP/nerdctl.log"

# A staging failure after pause must still unpause the container and remove temp state.
ln -s README.md "$TMP/live/bridge/config/unsupported-link"
: >"$TMP/nerdctl.log"
if "$BACKUP_DIR/prepare-backup-source.py" \
  --bridge "$TMP/live/bridge" \
  --login "$TMP/live/login" \
  --destination "$TMP/failing-staging" \
  --nerdctl "$TMP/bin/nerdctl" >/dev/null 2>&1; then
  echo "expected symlink staging failure" >&2
  exit 1
fi
cmp "$TMP/expected-nerdctl.log" "$TMP/nerdctl.log"
[[ ! -e "$TMP/failing-staging" ]]
if find "$TMP" -maxdepth 1 -type d -name '.matrix-instagram.*' | grep -q .; then
  echo "temporary staging directory leaked after failure" >&2
  exit 1
fi
rm "$TMP/live/bridge/config/unsupported-link"

python3 - "$TMP/staging" <<'PY'
import hashlib,json,sqlite3,sys
from pathlib import Path
root=Path(sys.argv[1])
text=(root/'manifest.json').read_text()
assert 'secret-value' not in text
m=json.loads(text)
assert m['consistency']=='container-paused; sqlite-online-backup'
assert m['file_count']==len(m['entries'])
for e in m['entries']:
 p=root/e['path']; assert p.is_file(); assert p.stat().st_size==e['size_bytes']; assert hashlib.sha256(p.read_bytes()).hexdigest()==e['sha256']
assert (root/'bridge/data/config.yaml').is_file()
assert (root/'bridge/data/registration.yaml').is_file()
assert not list((root/'bridge').rglob('*.log'))
assert not list((root/'bridge').rglob('*.db-wal'))
assert not list((root/'bridge').rglob('*.db-shm'))
c=sqlite3.connect(f"file:{root/'bridge/data/meta-instagram.db'}?mode=ro&immutable=1",uri=True)
assert c.execute('PRAGMA integrity_check').fetchone()[0]=='ok'
assert c.execute('SELECT count(*) FROM portal').fetchone()[0]==1
c.close()
assert not list((root/'bridge').rglob('*.db-wal'))
assert not list((root/'bridge').rglob('*.db-shm'))
assert json.load((root/'meta-instagram-login/session.json').open())['user_id']=='@instagram:test'
PY

grep -Fxq 'repository: rclone:gdrive_crocus:carnation-matrix-instagram' "$BACKUP_DIR/config.yaml"
grep -Fxq 'RESTIC_REPOSITORY=rclone:gdrive_crocus:carnation-matrix-instagram' "$BACKUP_DIR/matrix-instagram-restic-backup.env"
grep -Fq 'OnCalendar=*-*-* 02:30:00' "$BACKUP_DIR/systemd/matrix-instagram-restic-backup.timer"
grep -Fq 'ExecStart=/usr/local/libexec/carnation-restic-backup' "$BACKUP_DIR/systemd/matrix-instagram-restic-backup.service"

cat >"$TMP/bin/tailscale" <<'EOF'
#!/usr/bin/env bash
echo "tailscale must not run during dry-run" >&2
exit 99
EOF
chmod +x "$TMP/bin/tailscale"
setup_output="$(PATH="$TMP/bin:$PATH" "$ROOT/hosts/carnation/scripts/setup-backup.sh" dry-run)"
grep -Fq 'no SSH connection' <<<"$setup_output"
restore_output="$(PATH="$TMP/bin:$PATH" "$ROOT/hosts/carnation/scripts/restore-smoke.sh" dry-run)"
grep -Fq 'no SSH connection' <<<"$restore_output"

echo "carnation backup tests: OK"

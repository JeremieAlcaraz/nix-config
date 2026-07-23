#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BACKUP_DIR="$ROOT/hosts/bellflower/services/matrix-gmessages/backup"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p \
  "$TMP/live/tuwunel/media" \
  "$TMP/live/appservices" \
  "$TMP/live/bridge/config" \
  "$TMP/live/bridge/registration" \
  "$TMP/live/bridge/data/logs" \
  "$TMP/live/login" \
  "$TMP/live/tls"
printf 'MANIFEST-000001\n' >"$TMP/live/tuwunel/CURRENT"
printf 'rocks manifest\n' >"$TMP/live/tuwunel/MANIFEST-000001"
printf 'sst data\n' >"$TMP/live/tuwunel/000001.sst"
printf 'media\n' >"$TMP/live/tuwunel/media/blob"
printf 'registration: secret-value\n' >"$TMP/live/appservices/gmessages.yaml"
printf 'secret-value\n' >"$TMP/live/bridge/.env"
printf 'documentation only\n' >"$TMP/live/bridge/config/README.md"
printf 'documentation only\n' >"$TMP/live/bridge/registration/README.md"
printf 'bridge: config\n' >"$TMP/live/bridge/data/config.yaml"
printf 'bridge: registration\n' >"$TMP/live/bridge/data/registration.yaml"
printf 'ignored secret log\n' >"$TMP/live/bridge/data/logs/bridge.log"
printf 'ignored wal\n' >"$TMP/live/bridge/data/gmessages.db-wal"
printf 'ignored shm\n' >"$TMP/live/bridge/data/gmessages.db-shm"
printf '{"access_token":"secret-value","device_id":"fixture","user_id":"@bridge:test"}\n' >"$TMP/live/login/session.json"
printf 'cert\n' >"$TMP/live/tls/cert.pem"
printf 'secret-value\n' >"$TMP/live/tls/key.pem"

python3 - "$TMP/live/bridge/data/gmessages.db" <<'PY'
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
  --tuwunel-data "$TMP/live/tuwunel" \
  --appservices "$TMP/live/appservices" \
  --bridge "$TMP/live/bridge" \
  --login "$TMP/live/login" \
  --tls-proxy "$TMP/live/tls" \
  --destination "$TMP/staging" \
  --nerdctl "$TMP/bin/nerdctl"

cat >"$TMP/expected-nerdctl.log" <<'EOF'
pause matrix-gmessages
pause matrix-tuwunel
unpause matrix-tuwunel
unpause matrix-gmessages
EOF
cmp "$TMP/expected-nerdctl.log" "$TMP/nerdctl.log"

# A staging failure after pause must still unpause both containers and remove temp state.
ln -s 000001.sst "$TMP/live/tuwunel/unsupported-link"
: >"$TMP/nerdctl.log"
if "$BACKUP_DIR/prepare-backup-source.py" \
  --tuwunel-data "$TMP/live/tuwunel" \
  --appservices "$TMP/live/appservices" \
  --bridge "$TMP/live/bridge" \
  --login "$TMP/live/login" \
  --tls-proxy "$TMP/live/tls" \
  --destination "$TMP/failing-staging" \
  --nerdctl "$TMP/bin/nerdctl" >/dev/null 2>&1; then
  echo "expected symlink staging failure" >&2
  exit 1
fi
cmp "$TMP/expected-nerdctl.log" "$TMP/nerdctl.log"
[[ ! -e "$TMP/failing-staging" ]]
if find "$TMP" -maxdepth 1 -type d -name '.matrix-gmessages.*' | grep -q .; then
  echo "temporary staging directory leaked after failure" >&2
  exit 1
fi
rm "$TMP/live/tuwunel/unsupported-link"

python3 - "$TMP/staging" <<'PY'
import hashlib,json,sqlite3,sys
from pathlib import Path
root=Path(sys.argv[1])
text=(root/'manifest.json').read_text()
assert 'secret-value' not in text
m=json.loads(text)
assert m['consistency']=='containers-paused; sqlite-online-backup'
assert m['file_count']==len(m['entries'])
for e in m['entries']:
 p=root/e['path']; assert p.is_file(); assert p.stat().st_size==e['size_bytes']; assert hashlib.sha256(p.read_bytes()).hexdigest()==e['sha256']
assert (root/'tuwunel-data/CURRENT').is_file()
assert (root/'bridge/data/config.yaml').is_file()
assert (root/'bridge/data/registration.yaml').is_file()
assert not list((root/'bridge').rglob('*.log'))
assert not list((root/'bridge').rglob('*.db-wal'))
assert not list((root/'bridge').rglob('*.db-shm'))
c=sqlite3.connect(f"file:{root/'bridge/data/gmessages.db'}?mode=ro&immutable=1",uri=True)
assert c.execute('PRAGMA integrity_check').fetchone()[0]=='ok'
assert c.execute('SELECT count(*) FROM portal').fetchone()[0]==1
c.close()
assert not list((root/'bridge').rglob('*.db-wal'))
assert not list((root/'bridge').rglob('*.db-shm'))
assert json.load((root/'gmessages-login/session.json').open())['device_id']=='fixture'
PY

grep -Fxq 'repository: rclone:gdrive_crocus:bellflower-matrix-gmessages' "$BACKUP_DIR/config.yaml"
grep -Fxq 'RESTIC_REPOSITORY=rclone:gdrive_crocus:bellflower-matrix-gmessages' "$BACKUP_DIR/matrix-gmessages-restic-backup.env"
grep -Fq 'OnCalendar=*-*-* 01:50:00' "$BACKUP_DIR/systemd/matrix-gmessages-restic-backup.timer"
grep -Fq 'ExecStart=/usr/local/libexec/bellflower-restic-backup' "$BACKUP_DIR/systemd/matrix-gmessages-restic-backup.service"

cat >"$TMP/bin/tailscale" <<'EOF'
#!/usr/bin/env bash
echo "tailscale must not run during dry-run" >&2
exit 99
EOF
chmod +x "$TMP/bin/tailscale"
setup_output="$(PATH="$TMP/bin:$PATH" "$ROOT/hosts/bellflower/scripts/setup-backup.sh" dry-run)"
grep -Fq 'no SSH connection' <<<"$setup_output"
restore_output="$(PATH="$TMP/bin:$PATH" "$ROOT/hosts/bellflower/scripts/restore-smoke.sh" dry-run)"
grep -Fq 'no SSH connection' <<<"$restore_output"

echo "bellflower backup tests: OK"

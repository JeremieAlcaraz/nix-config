#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BACKUP_DIR="$ROOT/hosts/larkspur/services/matrix-core/backup"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p \
  "$TMP/live/data/tuwunel/media" \
  "$TMP/live/appservices" \
  "$TMP/live/tls-proxy" \
  "$TMP/live/element-web"
printf 'MANIFEST-000001\n' >"$TMP/live/data/tuwunel/CURRENT"
printf 'rocks manifest\n' >"$TMP/live/data/tuwunel/MANIFEST-000001"
printf 'sst data\n' >"$TMP/live/data/tuwunel/000001.sst"
printf 'media blob\n' >"$TMP/live/data/tuwunel/media/blob"
printf 'registration: secret-value\n' >"$TMP/live/appservices/meta.yaml"
printf 'registration: secret-value\n' >"$TMP/live/appservices/gmessages.yaml"
printf 'registration: secret-value\n' >"$TMP/live/appservices/meta-instagram.yaml"
printf 'MATRIX_ADMIN_PASSWORD=secret-value\n' >"$TMP/live/.env"
printf '{"access_token":"secret-value","device_id":"fixture","home_server":"test","user_id":"@admin:test"}\n' >"$TMP/live/data/admin-session.json"
printf 'events {}\n' >"$TMP/live/tls-proxy/nginx.conf"
printf 'cert\n' >"$TMP/live/tls-proxy/cert.pem"
printf 'secret-value\n' >"$TMP/live/tls-proxy/key.pem"
printf 'server {}\n' >"$TMP/live/element-web/nginx.conf"
printf '{"default_server_name":"test"}\n' >"$TMP/live/element-web/config.json"

mkdir -p "$TMP/bin"
cat >"$TMP/bin/nerdctl" <<EOF
#!/usr/bin/env bash
set -euo pipefail
printf '%s %s\n' "\$1" "\$2" >>'$TMP/nerdctl.log'
EOF
chmod +x "$TMP/bin/nerdctl"

"$BACKUP_DIR/prepare-backup-source.py" \
  --core "$TMP/live" \
  --destination "$TMP/staging" \
  --nerdctl "$TMP/bin/nerdctl"

cat >"$TMP/expected-nerdctl.log" <<'EOF'
pause matrix-core-tuwunel
unpause matrix-core-tuwunel
EOF
cmp "$TMP/expected-nerdctl.log" "$TMP/nerdctl.log"

# A staging failure after pause must still unpause the homeserver and remove temp state.
ln -s CURRENT "$TMP/live/data/tuwunel/unsupported-link"
: >"$TMP/nerdctl.log"
if "$BACKUP_DIR/prepare-backup-source.py" \
  --core "$TMP/live" \
  --destination "$TMP/failing-staging" \
  --nerdctl "$TMP/bin/nerdctl" >/dev/null 2>&1; then
  echo "expected symlink staging failure" >&2
  exit 1
fi
cmp "$TMP/expected-nerdctl.log" "$TMP/nerdctl.log"
[[ ! -e "$TMP/failing-staging" ]]
if find "$TMP" -maxdepth 1 -type d -name '.matrix-core.*' | grep -q .; then
  echo "temporary staging directory leaked after failure" >&2
  exit 1
fi
rm "$TMP/live/data/tuwunel/unsupported-link"

# A missing required file must fail closed before any pause.
mv "$TMP/live/data/admin-session.json" "$TMP/live/data/admin-session.json.away"
: >"$TMP/nerdctl.log"
if "$BACKUP_DIR/prepare-backup-source.py" \
  --core "$TMP/live" \
  --destination "$TMP/missing-staging" \
  --nerdctl "$TMP/bin/nerdctl" >/dev/null 2>&1; then
  echo "expected missing-file preflight failure" >&2
  exit 1
fi
if [[ -s "$TMP/nerdctl.log" ]]; then
  echo "preflight failure paused the homeserver" >&2
  exit 1
fi
mv "$TMP/live/data/admin-session.json.away" "$TMP/live/data/admin-session.json"

python3 - "$TMP/staging" <<'PY'
import hashlib,json,sys
from pathlib import Path
root=Path(sys.argv[1])
text=(root/'manifest.json').read_text()
assert 'secret-value' not in text
m=json.loads(text)
assert m['consistency']=='homeserver-paused; rocksdb-quiesced-copy'
assert m['file_count']==len(m['entries'])
for e in m['entries']:
 p=root/e['path']; assert p.is_file(); assert p.stat().st_size==e['size_bytes']; assert hashlib.sha256(p.read_bytes()).hexdigest()==e['sha256']
assert (root/'tuwunel-data/CURRENT').is_file()
assert (root/'tuwunel-data/media/blob').is_file()
assert len(list((root/'appservices').glob('*.yaml')))==3
assert (root/'core/.env').is_file()
session=json.load((root/'core/data/admin-session.json').open())
assert session['user_id']=='@admin:test'
assert (root/'tls-proxy/key.pem').is_file()
assert (root/'tls-proxy/cert.pem').is_file()
assert (root/'element-web/config.json').is_file()
PY

grep -Fxq 'repository: rclone:gdrive_crocus:larkspur-matrix-core' "$BACKUP_DIR/config.yaml"
grep -Fxq 'RESTIC_REPOSITORY=rclone:gdrive_crocus:larkspur-matrix-core' "$BACKUP_DIR/matrix-core-restic-backup.env"
grep -Fq 'OnCalendar=*-*-* 02:50:00' "$BACKUP_DIR/systemd/matrix-core-restic-backup.timer"
grep -Fq 'ExecStart=/usr/local/libexec/larkspur-restic-backup' "$BACKUP_DIR/systemd/matrix-core-restic-backup.service"

cat >"$TMP/bin/tailscale" <<'EOF'
#!/usr/bin/env bash
echo "tailscale must not run during dry-run" >&2
exit 99
EOF
chmod +x "$TMP/bin/tailscale"
setup_output="$(PATH="$TMP/bin:$PATH" "$ROOT/hosts/larkspur/scripts/setup-backup.sh" dry-run)"
grep -Fq 'no SSH connection' <<<"$setup_output"
restore_output="$(PATH="$TMP/bin:$PATH" "$ROOT/hosts/larkspur/scripts/restore-smoke.sh" dry-run)"
grep -Fq 'no SSH connection' <<<"$restore_output"

echo "larkspur backup tests: OK"

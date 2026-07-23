#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BACKUP_DIR="$ROOT/hosts/clover/services/cliproxyapi/backup"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/live/auth/logs"
cat >"$TMP/live/config.yaml" <<'EOF'
host: 127.0.0.1
port: 9768
auth-dir: /var/lib/cliproxyapi/auth
api-keys:
  - secret-value-that-must-not-enter-manifest
remote-management: false
debug: false
EOF
cat >"$TMP/live/auth/provider.json" <<'EOF'
{"access_token":"secret-value-that-must-not-enter-manifest","refresh_token":"fixture"}
EOF
printf 'ignored log secret\n' >"$TMP/live/auth/logs/main.log"
chmod 0600 "$TMP/live/config.yaml" "$TMP/live/auth/provider.json"

"$BACKUP_DIR/prepare-backup-source.py" \
  --config "$TMP/live/config.yaml" \
  --auth "$TMP/live/auth" \
  --destination "$TMP/staging"

python3 - "$TMP/staging" <<'PY'
import hashlib
import json
from pathlib import Path
import sys

root = Path(sys.argv[1])
manifest_text = (root / "manifest.json").read_text()
assert "secret-value" not in manifest_text
manifest = json.loads(manifest_text)
assert manifest["excluded"] == ["auth/logs"]
assert manifest["file_count"] == 2
assert not (root / "auth" / "logs").exists()
assert json.load((root / "auth" / "provider.json").open())["refresh_token"] == "fixture"
for entry in manifest["entries"]:
    path = root / entry["path"]
    assert path.is_file()
    assert path.stat().st_size == entry["size_bytes"]
    assert hashlib.sha256(path.read_bytes()).hexdigest() == entry["sha256"]
PY

[[ "$(stat -f '%Lp' "$TMP/staging/config.yaml" 2>/dev/null || stat -c '%a' "$TMP/staging/config.yaml")" == 600 ]]
[[ "$(stat -f '%Lp' "$TMP/staging/auth/provider.json" 2>/dev/null || stat -c '%a' "$TMP/staging/auth/provider.json")" == 600 ]]

grep -Fxq 'repository: rclone:gdrive_crocus:clover-cliproxyapi' "$BACKUP_DIR/config.yaml"
grep -Fxq 'RESTIC_REPOSITORY=rclone:gdrive_crocus:clover-cliproxyapi' "$BACKUP_DIR/cliproxyapi-restic-backup.env"
grep -Fxq 'XDG_CACHE_HOME=/root/.cache' "$BACKUP_DIR/cliproxyapi-restic-backup.env"
grep -Fq 'OnCalendar=*-*-* 01:30:00' "$BACKUP_DIR/systemd/cliproxyapi-restic-backup.timer"
grep -Fq 'RandomizedDelaySec=10m' "$BACKUP_DIR/systemd/cliproxyapi-restic-backup.timer"
grep -Fq 'ExecStart=/usr/local/libexec/clover-restic-backup' "$BACKUP_DIR/systemd/cliproxyapi-restic-backup.service"

mkdir -p "$TMP/bin"
cat >"$TMP/bin/tailscale" <<'EOF'
#!/usr/bin/env bash
echo "tailscale must not run during dry-run" >&2
exit 99
EOF
chmod +x "$TMP/bin/tailscale"

setup_output="$(PATH="$TMP/bin:$PATH" "$ROOT/hosts/clover/scripts/setup-backup.sh" dry-run)"
grep -Fq 'no SSH connection' <<<"$setup_output"
restore_output="$(PATH="$TMP/bin:$PATH" "$ROOT/hosts/clover/scripts/restore-smoke.sh" dry-run)"
grep -Fq 'no SSH connection' <<<"$restore_output"

echo "clover backup tests: OK"

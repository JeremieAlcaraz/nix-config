#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in
  dry-run|apply) ;;
  *) echo "usage: $0 [dry-run|apply] [larkspur]" >&2; exit 2 ;;
esac

cat <<'EOF'
Larkspur isolated restore-smoke plan
  repository: rclone:gdrive_crocus:larkspur-matrix-core
  snapshot:   latest host=larkspur tags=larkspur,matrix-core
  target:     a new temporary directory inside Larkspur
  checks:     manifest hashes, RocksDB shape, media presence, appservice/TLS/env/admin-session state
  cleanup:    remove the temporary restore directory on exit
  production: containers and /opt/matrix remain untouched
EOF

if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: no SSH connection, repository read or temporary restore was performed."
  exit 0
fi

[[ "$CONFIRMATION" == larkspur ]] || {
  echo "apply requires exact confirmation: $0 apply larkspur" >&2
  exit 2
}

tailscale ssh root@larkspur 'bash -s' <<'REMOTE'
set -euo pipefail
ENV_FILE=/etc/larkspur/matrix-core-restic-backup.env
[[ -r "$ENV_FILE" ]] || { echo "missing backup environment" >&2; exit 1; }
# shellcheck disable=SC1090
source "$ENV_FILE"
[[ "$RESTIC_REPOSITORY" == "rclone:gdrive_crocus:larkspur-matrix-core" ]] || {
  echo "refusing unexpected repository" >&2
  exit 2
}
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG XDG_CACHE_HOME
RESTORE_DIR="$(mktemp -d /var/tmp/larkspur-restore-smoke.XXXXXX)"
cleanup() { rm -rf "$RESTORE_DIR"; }
trap cleanup EXIT

restic restore latest \
  --host larkspur \
  --tag larkspur \
  --tag matrix-core \
  --target "$RESTORE_DIR"

ROOT="$(find "$RESTORE_DIR" -type d -path '*/var/lib/larkspur-backup/matrix-core' -print -quit)"
[[ -n "$ROOT" ]] || { echo "restored staging root missing" >&2; exit 1; }

python3 - "$ROOT" <<'PY'
import hashlib
import json
from pathlib import Path
import sys

root = Path(sys.argv[1])
manifest = json.load((root / "manifest.json").open())
assert manifest["format"] == 1
assert manifest["consistency"] == "homeserver-paused; rocksdb-quiesced-copy"
assert manifest["file_count"] == len(manifest["entries"])
assert manifest["paused_seconds"] <= 30

def digest(path: Path) -> str:
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(chunk)
    return value.hexdigest()

for entry in manifest["entries"]:
    path = root / entry["path"]
    assert path.is_file()
    assert path.stat().st_size == entry["size_bytes"]
    assert digest(path) == entry["sha256"]

rocks = root / "tuwunel-data"
assert (rocks / "CURRENT").is_file()
assert list(rocks.glob("MANIFEST-*"))
assert list(rocks.glob("*.sst"))
assert (rocks / "media").is_dir()
media_files = [p for p in (rocks / "media").rglob("*") if p.is_file()]
assert media_files

appservices = list((root / "appservices").glob("*.yaml"))
assert len(appservices) >= 3

admin_session = json.load((root / "core" / "data" / "admin-session.json").open())
assert {"access_token", "user_id"} <= set(admin_session)
assert (root / "core" / ".env").is_file()

assert (root / "tls-proxy" / "nginx.conf").is_file()
assert (root / "tls-proxy" / "cert.pem").is_file()
assert (root / "tls-proxy" / "key.pem").is_file()
assert list((root / "element-web").glob("*.json"))
print(
    f"restore smoke OK: files={manifest['file_count']} bytes={manifest['total_bytes']} "
    f"paused_seconds={manifest['paused_seconds']} appservices={len(appservices)} "
    f"media_files={len(media_files)}"
)
PY
REMOTE

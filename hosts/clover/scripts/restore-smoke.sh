#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in
  dry-run|apply) ;;
  *) echo "usage: $0 [dry-run|apply] [clover]" >&2; exit 2 ;;
esac

cat <<'EOF'
Clover isolated restore-smoke plan
  repository: rclone:gdrive_crocus:clover-cliproxyapi
  snapshot:   latest host=clover tags=clover,cliproxyapi
  target:     a new temporary directory inside Clover
  checks:     manifest hashes, config structure, valid JSON auth state, logs excluded
  cleanup:    remove the temporary restore directory on exit
  production: CLIProxyAPI service, config and auth paths remain untouched
EOF

if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: no SSH connection, repository read or temporary restore was performed."
  exit 0
fi

[[ "$CONFIRMATION" == clover ]] || {
  echo "apply requires exact confirmation: $0 apply clover" >&2
  exit 2
}

tailscale ssh root@clover 'bash -s' <<'REMOTE'
set -euo pipefail
ENV_FILE=/etc/clover/cliproxyapi-restic-backup.env
[[ -r "$ENV_FILE" ]] || { echo "missing backup environment" >&2; exit 1; }
# shellcheck disable=SC1090
source "$ENV_FILE"
[[ "$RESTIC_REPOSITORY" == "rclone:gdrive_crocus:clover-cliproxyapi" ]] || {
  echo "refusing unexpected repository" >&2
  exit 2
}
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG XDG_CACHE_HOME
RESTORE_DIR="$(mktemp -d /var/tmp/clover-restore-smoke.XXXXXX)"
cleanup() { rm -rf "$RESTORE_DIR"; }
trap cleanup EXIT

restic restore latest \
  --host clover \
  --tag clover \
  --tag cliproxyapi \
  --target "$RESTORE_DIR"

ROOT="$(find "$RESTORE_DIR" -type d -path '*/var/lib/clover-backup/cliproxyapi' -print -quit)"
[[ -n "$ROOT" ]] || { echo "restored staging root missing" >&2; exit 1; }

python3 - "$ROOT" <<'PY'
import hashlib
import json
from pathlib import Path
import sys

root = Path(sys.argv[1])
manifest = json.load((root / "manifest.json").open())
assert manifest["format"] == 1
assert manifest["excluded"] == ["auth/logs"]
assert not (root / "auth" / "logs").exists()
assert manifest["file_count"] == len(manifest["entries"])
assert manifest["file_count"] >= 2

def digest(path: Path) -> str:
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(chunk)
    return value.hexdigest()

json_auth = 0
for entry in manifest["entries"]:
    path = root / entry["path"]
    assert path.is_file()
    assert path.stat().st_size == entry["size_bytes"]
    assert digest(path) == entry["sha256"]
    if entry["kind"] == "json-auth":
        with path.open() as stream:
            json.load(stream)
        json_auth += 1
assert json_auth >= 1

config = root / "config.yaml"
keys = set()
for raw in config.read_text(errors="strict").splitlines():
    if raw and not raw[0].isspace() and not raw.lstrip().startswith("#") and ":" in raw:
        keys.add(raw.split(":", 1)[0].strip())
required = {"host", "port", "auth-dir", "api-keys", "remote-management"}
assert required <= keys
print(
    f"restore smoke OK: files={manifest['file_count']} "
    f"bytes={manifest['total_bytes']} json_auth={json_auth} logs_excluded=true"
)
PY
REMOTE

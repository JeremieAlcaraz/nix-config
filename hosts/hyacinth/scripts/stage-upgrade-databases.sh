#!/usr/bin/env bash
# Export only four DBs from one exact Restic snapshot, never runtime credentials.
set -euo pipefail
umask 077
if [[ "$#" -ne 2 || "$1" != --snapshot || ! "$2" =~ ^[0-9a-f]{64}$ ]]; then
  echo 'Usage: bash hosts/hyacinth/scripts/stage-upgrade-databases.sh --snapshot <64-hex-id>' >&2
  exit 2
fi
SNAPSHOT="$2"
BASE="$HOME/.local/state/infra/hermes-upgrade-842"
mkdir -p "$BASE"
chmod 700 "$BASE"
DEST="$(mktemp -d "$BASE/databases.XXXXXX")"
ARCHIVE="$DEST/export.tgz"
cleanup() { rm -f "$ARCHIVE"; }
trap cleanup EXIT
# The only interpolated remote value is an exact 64-hex snapshot ID.
ssh -o BatchMode=yes -o ConnectTimeout=10 crocus "pct exec 136 -- bash -s -- '$SNAPSHOT'" > "$ARCHIVE" <<'REMOTE'
set -euo pipefail
umask 077
# shellcheck disable=SC1091
source /etc/hyacinth/hermes-runtime-restic-backup.env
[[ "$RESTIC_REPOSITORY" == 'rclone:gdrive_crocus:hyacinth-hermes-runtime' ]] || exit 2
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG XDG_CACHE_HOME
RESTORE="$(mktemp -d /var/tmp/hyacinth-upgrade-export.XXXXXX)"
cleanup() { rm -rf "$RESTORE"; }
trap cleanup EXIT
restic restore "$1" --host hyacinth --tag hyacinth --tag hermes-gateway --target "$RESTORE" >&2
ROOT="$(find "$RESTORE" -type d -path '*/var/lib/hyacinth-backup/hermes-runtime' -print -quit)"
[[ -n "$ROOT" ]] || exit 1
# No auth.json, .env, config, skills, memories or sessions are exported.
tar -C "$ROOT" -czf - state.db kanban.db verification_evidence.db response_store.db
REMOTE
python3 - "$DEST" "$SNAPSHOT" <<'PY'
import hashlib
import json
from pathlib import Path
import sqlite3
import sys
import tarfile

root = Path(sys.argv[1])
expected = {'state.db', 'kanban.db', 'verification_evidence.db', 'response_store.db'}
with tarfile.open(root / 'export.tgz', 'r:gz') as archive:
    members = archive.getmembers()
    assert len(members) == len(expected) and {m.name for m in members} == expected
    for member in members:
        assert member.isfile() and member.size <= 1024**3, 'unexpected archive entry'
        stream = archive.extractfile(member)
        assert stream is not None
        with (root / member.name).open('xb') as target:
            for chunk in iter(lambda: stream.read(1024 * 1024), b''):
                target.write(chunk)
checksums = {}
for name in sorted(expected):
    path = root / name
    path.chmod(0o600)
    connection = sqlite3.connect(f'file:{path}?mode=ro&immutable=1', uri=True)
    try:
        assert connection.execute('PRAGMA integrity_check').fetchone()[0] == 'ok', name
    finally:
        connection.close()
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    checksums[name] = digest.hexdigest()
report = {'snapshot': sys.argv[2], 'databases': checksums, 'credentials_exported': False}
(root / 'snapshot.json').write_text(json.dumps(report, indent=2) + '\n')
(root / 'snapshot.json').chmod(0o600)
print(f'Private database staging verified: {root}')
PY

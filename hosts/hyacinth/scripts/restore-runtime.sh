#!/usr/bin/env bash
# Restore the Hermes runtime (HERMES_HOME) from Restic onto a CT whose HERMES_HOME is empty:
# rebuild of Hyacinth or recreation rehearsal (infra#901). Implements steps 1-3 and 6 of
# "Production restore" (services/hermes-gateway/backup/README.md) for a fresh host only.
# Read-only on the repository (--no-lock); never overwrites an existing HERMES_HOME, never
# installs the backup timer (it writes as host "hyacinth": see setup-backup.sh) and never
# starts Hermes. Credentials: rclone from secrets/common.yaml (SOPS), Restic password from
# 1Password (op-work tmux session); files land at the setup-backup.sh paths, 0600.
# shellcheck disable=SC2029 # Validated values are intentionally expanded before remote pct execution.
set -euo pipefail

# 1Password : service account `agents` (Trousseau op-service-account / agents) si présent,
# sinon l'app. Le token n'est passé qu'au processus op (infra#954).
op() {
  local token
  if [[ -z "${OP_SERVICE_ACCOUNT_TOKEN:-}" ]] && token="$(/usr/bin/security find-generic-password -s op-service-account -a agents -w 2>/dev/null)"; then
    OP_SERVICE_ACCOUNT_TOKEN="$token" command op "$@"
  else
    command op "$@"
  fi
}

CTID="${HYACINTH_CTID:-136}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
HERMES_DIR=/root/.hermes
SNAPSHOT="${HYACINTH_RESTORE_SNAPSHOT:-latest}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
COMMON_SECRETS="${CROCUS_COMMON_SECRETS_FILE:-$ROOT/secrets/common.yaml}"
RESTIC_PASSWORD_REF="op://agents/hermes-runtime-restic-password/password"
MODE="${1:-dry-run}"
# Cutover (#901) onto a CT that already holds a rehearsal runtime: entries covered by the
# backup are moved aside to /root/.local/state/hermes-pre-cutover-<UTC> (never deleted)
# before the restore; the Git checkout, node/ and bin/ stay. Requires an exact snapshot.
REPLACE="${HYACINTH_RESTORE_REPLACE:-0}"

[[ "$CTID" =~ ^[0-9]+$ ]] || { echo "invalid HYACINTH_CTID" >&2; exit 2; }
[[ "$SNAPSHOT" =~ ^(latest|[a-f0-9]{8,64})$ ]] || { echo "invalid HYACINTH_RESTORE_SNAPSHOT" >&2; exit 2; }
[[ "$REPLACE" == 0 || ( "$REPLACE" == 1 && "$SNAPSHOT" != latest ) ]] || { echo "HYACINTH_RESTORE_REPLACE=1 requires an exact HYACINTH_RESTORE_SNAPSHOT" >&2; exit 2; }
PLANNOTATOR_SNAPSHOT="${HYACINTH_RESTORE_PLANNOTATOR_SNAPSHOT:-latest}"
[[ "$PLANNOTATOR_SNAPSHOT" =~ ^(latest|[a-f0-9]{8,64})$ ]] || { echo "invalid HYACINTH_RESTORE_PLANNOTATOR_SNAPSHOT" >&2; exit 2; }
log() { printf '[hyacinth-restore] %s\n' "$*"; }
ct() { ssh -o BatchMode=yes -o ConnectTimeout=10 "$PROXMOX_NODE" "pct exec ${CTID} -- $*"; }

log "plan: snapshot ${SNAPSHOT} (host hyacinth, tags hyacinth,hermes-gateway) -> CT ${CTID}:${HERMES_DIR}"
log "checking CT ${CTID}: running, ${HERMES_DIR} empty or absent (or replace mode), gateway not active"
ct bash -s -- "$HERMES_DIR" "$REPLACE" <<'REMOTE'
set -euo pipefail
[ "$2" = 1 ] || [ ! -e "$1" ] || [ -z "$(ls -A "$1")" ] || { echo "$1 is not empty; refusing to restore over it" >&2; exit 1; }
for unit in hermes-gateway hermes-desktop-backend plannotator-inbox; do
  ! systemctl is-active --quiet "$unit.service" || { echo "$unit is active; refusing" >&2; exit 1; }
done
REMOTE

case "$MODE" in
  dry-run) log "DRY RUN: no secret read, package, credential or file written."; exit 0 ;;
  apply) [[ "${2:-}" == "$CTID" ]] || { echo "apply requires the exact CT id: $0 apply $CTID" >&2; exit 2; } ;;
  *) echo "usage: $0 [dry-run|apply <ctid>]" >&2; exit 2 ;;
esac
[[ -n "${TMUX:-}" ]] || { echo "apply requires the authenticated 1Password tmux session" >&2; exit 2; }
for c in sops yq jq op; do command -v "$c" >/dev/null || { echo "$c is required" >&2; exit 1; }; done

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
chmod 0700 "$TMP_DIR"
sops -d "$COMMON_SECRETS" >"$TMP_DIR/common.yaml"
TOKEN_JSON="$(yq -er '.rclone.gdrive_crocus.token_json' "$TMP_DIR/common.yaml")"
jq -e 'type == "object" and (.refresh_token | type == "string" and length > 0)' <<<"$TOKEN_JSON" >/dev/null
mkdir -m 0700 "$TMP_DIR/creds"
cat >"$TMP_DIR/creds/rclone.conf" <<EOF
[gdrive_crocus]
type = drive
client_id = $(yq -er '.rclone.gdrive_crocus.client_id' "$TMP_DIR/common.yaml")
client_secret = $(yq -er '.rclone.gdrive_crocus.client_secret' "$TMP_DIR/common.yaml")
scope = drive
token = $TOKEN_JSON
root_folder_id = $(yq -er '.rclone.gdrive_crocus.root_folder_id' "$TMP_DIR/common.yaml")
pacer_min_sleep = $(yq -er '.rclone.gdrive_crocus.pacer_min_sleep // "200ms"' "$TMP_DIR/common.yaml")
pacer_burst = $(yq -er '.rclone.gdrive_crocus.pacer_burst // 1' "$TMP_DIR/common.yaml")
EOF
op read --account my.1password.eu "$RESTIC_PASSWORD_REF" >"$TMP_DIR/creds/restic-password"
[[ -s "$TMP_DIR/creds/restic-password" ]] || { echo "empty Restic password" >&2; exit 1; }
chmod 0600 "$TMP_DIR/creds/"*
rm -f "$TMP_DIR/common.yaml"

log "installing restic/rclone and the repository credentials (0600)"
COPYFILE_DISABLE=1 tar --no-xattrs -C "$TMP_DIR/creds" -cf - rclone.conf restic-password | ct bash -c "'
set -euo pipefail; umask 077
export DEBIAN_FRONTEND=noninteractive
command -v restic >/dev/null && command -v rclone >/dev/null || { apt-get update -q; apt-get install -y -q --no-install-recommends restic rclone ca-certificates; }
tmp=\$(mktemp -d); tar -xf - -C \"\$tmp\"
install -d -m 0700 /root/.config/rclone /root/.config/restic
install -m 0600 \"\$tmp/rclone.conf\" /root/.config/rclone/rclone.conf
install -m 0600 \"\$tmp/restic-password\" /root/.config/restic/hyacinth-hermes-runtime-password
rm -rf \"\$tmp\"'"

log "restoring, verifying the manifest and installing files with their recorded owner/mode"
ASIDE="/root/.local/state/hermes-pre-cutover-$(date -u +%Y%m%dT%H%M%SZ)"
ct bash -s -- "$HERMES_DIR" "$SNAPSHOT" "$REPLACE" "$ASIDE" <<'REMOTE'
set -euo pipefail
umask 077
HERMES_DIR="$1" SNAPSHOT="$2" REPLACE="$3" ASIDE="$4"
export RESTIC_REPOSITORY=rclone:gdrive_crocus:hyacinth-hermes-runtime
export RESTIC_PASSWORD_FILE=/root/.config/restic/hyacinth-hermes-runtime-password
export RCLONE_CONFIG=/root/.config/rclone/rclone.conf
WORK="$(mktemp -d /var/tmp/hyacinth-restore.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
# Resolve once, then restore that exact snapshot (a backup may land meanwhile).
ID="$(restic snapshots --no-lock --json --host hyacinth --tag hyacinth,hermes-gateway "$SNAPSHOT" \
  | python3 -I -c 'import json,sys; s=json.load(sys.stdin)[-1]; print(s["id"]); print("snapshot:", s["short_id"], s["time"][:19], file=sys.stderr)')"
[[ "$ID" =~ ^[a-f0-9]{64}$ ]] || { echo "snapshot not found" >&2; exit 1; }
restic restore "$ID" --no-lock --target "$WORK" >/dev/null
STAGING="$(find "$WORK" -type d -path '*/var/lib/hyacinth-backup/hermes-runtime' -print -quit)"
[ -n "$STAGING" ] || { echo "restored staging root missing" >&2; exit 1; }
python3 -I - "$STAGING" "$HERMES_DIR" "$REPLACE" "$ASIDE" <<'PY'
import hashlib, json, os, shutil, sqlite3, sys
from pathlib import Path
staging, home = Path(sys.argv[1]), Path(sys.argv[2])
replace, aside = sys.argv[3] == "1", Path(sys.argv[4])
manifest = json.loads((staging / "manifest.json").read_text())
assert manifest["format"] == 1 and manifest["file_count"] == len(manifest["entries"])
def digest(p):
    h = hashlib.sha256()
    with p.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()
for e in manifest["entries"]:
    p = staging / e["path"]
    assert ".." not in Path(e["path"]).parts and not Path(e["path"]).is_absolute(), e["path"]
    assert p.is_file() and p.stat().st_size == e["size_bytes"] and digest(p) == e["sha256"], e["path"]
for name in ("state.db", "kanban.db", "verification_evidence.db", "response_store.db"):
    assert (staging / name).is_file(), name
for e in manifest["entries"]:
    p = staging / e["path"]
    with p.open("rb") as f:
        if f.read(16) != b"SQLite format 3\x00":
            continue
    c = sqlite3.connect(f"file:{p}?mode=ro&immutable=1", uri=True)
    assert c.execute("PRAGMA integrity_check").fetchone()[0] == "ok", e["path"]
    c.close()
home.mkdir(mode=0o700, exist_ok=True)
if replace:
    # Every top-level name the backup covers, with SQLite sidecars: the rehearsal copies go
    # aside whole, so no stale session/cron/memory file survives next to the restored ones.
    tops = {Path(e["path"]).parts[0] for e in manifest["entries"]} - {"manifest.json"}
    tops |= {t + s for t in tops if t.endswith(".db") for s in ("-wal", "-shm", "-journal")}
    moved = [n for n in sorted(tops) if (home / n).exists() or (home / n).is_symlink()]
    aside.mkdir(mode=0o700, parents=True)
    for name in moved:
        os.rename(home / name, aside / name)
    print(f"moved aside {len(moved)} entries to {aside}")
else:
    assert not any(home.iterdir()), "HERMES_HOME became non-empty"
for e in manifest["entries"]:
    dst = home / e["path"]
    dst.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    shutil.copyfile(staging / e["path"], dst)
    os.chown(dst, e["source_uid"], e["source_gid"])
    os.chmod(dst, e["source_mode"])
os.chmod(home, 0o700)
print(f"restored files={manifest['file_count']} bytes={manifest['total_bytes']} into {home}")
PY
REMOTE

log "restoring the Plannotator inbox state (/root/.plannotator) when backed up and still absent (or replace mode)"
ct bash -s -- "$REPLACE" "$PLANNOTATOR_SNAPSHOT" "$ASIDE" <<'REMOTE'
set -euo pipefail
umask 077
REPLACE="$1" PSNAP="$2" ASIDE="$3"
export RESTIC_REPOSITORY=rclone:gdrive_crocus:hyacinth-hermes-runtime
export RESTIC_PASSWORD_FILE=/root/.config/restic/hyacinth-hermes-runtime-password
export RCLONE_CONFIG=/root/.config/rclone/rclone.conf
DEST=/root/.plannotator
if [ "$REPLACE" != 1 ] && [ -e "$DEST" ] && [ -n "$(ls -A "$DEST")" ]; then echo "$DEST not empty; left untouched"; exit 0; fi
ID="$(restic snapshots --no-lock --json --host hyacinth --tag hyacinth,plannotator-inbox --path "$DEST" "$PSNAP" \
  | python3 -I -c 'import json,sys; s=json.load(sys.stdin); print(s[-1]["id"] if s else "")')"
if [ -z "$ID" ]; then echo "no plannotator-inbox snapshot; skipped"; exit 0; fi
[[ "$ID" =~ ^[a-f0-9]{64}$ ]] || { echo "invalid plannotator snapshot id" >&2; exit 1; }
if [ "$REPLACE" = 1 ] && [ -e "$DEST" ]; then mkdir -p -m 0700 "$ASIDE"; mv "$DEST" "$ASIDE/plannotator"; echo "moved $DEST aside"; fi
rmdir "$DEST" 2>/dev/null || true
# restic restores the absolute path with its recorded owner and modes.
restic restore "$ID" --no-lock --target / --include "$DEST" >/dev/null
echo "restored $(find "$DEST" -type f | wc -l) Plannotator files"
REMOTE
# Beeper Server state is deliberately NOT restored here: a second live copy of the same
# device sessions must never talk to Beeper cloud while the old host runs (beeper-server/README.md).
# It is restored only at cutover, with the old server stopped: hyacinth-beeper-backup restore.
log "OK: runtime restored; Hermes not started, backup timer not installed"

#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
case "$MODE" in
  dry-run|apply) ;;
  *) echo "Usage: $0 [dry-run|apply]" >&2; exit 2 ;;
esac

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SOURCE_SECRET="${RCLONE_OAUTH_SOURCE_SECRET:-$REPO_ROOT/hosts/marigold/secrets/marigold.yaml}"
CONFIG="${RCLONE_CONFIG_FILE:-$HOME/c/dotfiles/rclone/rclone.conf}"
BACKUP_DIR="${RCLONE_CONFIG_BACKUP_DIR:-$HOME/.config/rclone/backups}"
RCLONE_BIN="${RCLONE_BIN:-/usr/local/bin/rclone}"
REMOTES=(gdrive_backup gdrive_root)

command -v sops >/dev/null 2>&1 || { echo "sops is required" >&2; exit 1; }
[[ -x "$RCLONE_BIN" ]] || { echo "Missing rclone binary: $RCLONE_BIN" >&2; exit 1; }
[[ -f "$SOURCE_SECRET" ]] || { echo "Missing encrypted source: $SOURCE_SECRET" >&2; exit 1; }
[[ -f "$CONFIG" ]] || { echo "Missing rclone config: $CONFIG" >&2; exit 1; }

if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN"
  echo "Encrypted OAuth source: $SOURCE_SECRET"
  echo "Target rclone config: $CONFIG"
  echo "Rollback directory outside Git: $BACKUP_DIR"
  printf 'Remotes: %s\n' "${REMOTES[*]}"
  echo "Would back up the target, replace client_id/client_secret/token without displaying them, test both remotes, and restart the GDrive LaunchAgent."
  exit 0
fi

mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"
backup="$BACKUP_DIR/rclone.conf.backup-$(date +%Y%m%d-%H%M%S)-before-infra-oauth"
cp -p "$CONFIG" "$backup"
chmod 600 "$backup"

sops --decrypt --output-type json "$SOURCE_SECRET" | CONFIG_PATH="$CONFIG" python3 -c '
import json, os, re, sys
from pathlib import Path

secret = json.load(sys.stdin)["rclone"]["gdrive"]
for required in ("client_id", "client_secret", "token_json"):
    if not secret.get(required):
        raise SystemExit(f"missing encrypted value: rclone.gdrive.{required}")
path = Path(os.environ["CONFIG_PATH"])
text = path.read_text()

for section in ("gdrive_backup", "gdrive_root"):
    pattern = rf"(?ms)(^\[{re.escape(section)}\]\s*$)(.*?)(?=^\[|\Z)"
    match = re.search(pattern, text)
    if not match:
        raise SystemExit(f"missing section: {section}")
    body = match.group(2)
    for key, value in (
        ("client_id", secret["client_id"]),
        ("client_secret", secret["client_secret"]),
        ("token", secret["token_json"]),
    ):
        key_pattern = rf"(?m)^{key}\s*=.*$"
        if re.search(key_pattern, body):
            body = re.sub(key_pattern, f"{key} = {value}", body)
        else:
            body = f"\n{key} = {value}" + body
    text = text[:match.start(2)] + body + text[match.end(2):]

path.write_text(text)
os.chmod(path, 0o600)
'

echo "OAuth state converged; secret values were not displayed. Backup: $backup"
for remote in "${REMOTES[@]}"; do
  "$RCLONE_BIN" lsd "${remote}:" --config "$CONFIG" --max-depth 1 >/dev/null
  echo "OK: ${remote}:"
done

uid="$(id -u)"
launchctl kickstart -k "gui/${uid}/com.jeremie.rclone-gdrive"
echo "Restarted com.jeremie.rclone-gdrive."

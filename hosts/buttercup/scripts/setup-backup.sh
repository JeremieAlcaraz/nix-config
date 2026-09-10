#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in dry-run|check|apply) ;; *) echo "usage: $0 [dry-run|check|apply] [buttercup]" >&2; exit 2;; esac
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
BACKUP_DIR="$ROOT/hosts/buttercup/services/mimibook/backup"
HOST=buttercup
SECRETS="${BUTTERCUP_SECRETS_FILE:-$ROOT/hosts/buttercup/secrets/buttercup.yaml}"
DAISY_SECRETS="${DAISY_SECRETS_FILE:-$ROOT/hosts/daisy/secrets/daisy.yaml}"

cat <<'PLAN'
Buttercup Mimibook backup plan
  source:      coherent staging of Review Core, control Git, proposal worktrees and controller state
  excluded:    Git credential, Mutagen runtime mirror, node_modules, PDFs, caches and browser Cover drafts
  repository:  rclone:gdrive_capsule:mimibook (Restic encrypted)
  schedule:    daily 02:40 + up to 10 minutes jitter
  retention:   7 daily / 4 weekly
  units:       mimibook-restic-backup.service + .timer
PLAN
if [[ "$MODE" = dry-run ]]; then
  echo 'DRY RUN: no SSH, secret decryption, package, unit, backup or restore mutation occurred.'
  exit 0
fi
# shellcheck disable=SC2016 # Commands and jq filters expand only on Buttercup.
remote_check='set -euo pipefail
[[ -d /var/lib/mimibook ]]
systemctl is-active --quiet mimibook.service
if systemctl list-unit-files mimibook-restic-backup.timer --no-legend 2>/dev/null | grep -q mimibook-restic-backup.timer; then
 systemctl is-enabled --quiet mimibook-restic-backup.timer
 test -x /usr/local/libexec/mimibook-prepare-backup-source
 test -x /usr/local/libexec/mimibook-restic-backup
 test -x /usr/local/libexec/mimibook-validate-restored-backup
 systemctl is-active --quiet mimibook-restic-backup.timer
 test -s /var/lib/mimibook-backup/last-success.json
 jq -e '\''type == "object" and (.id | type == "string" and length > 0) and .hostname == "buttercup" and (.tags | index("mimibook"))'\'' /var/lib/mimibook-backup/last-success.json >/dev/null
 snapshot_epoch=$(date -d "$(jq -r .time /var/lib/mimibook-backup/last-success.json)" +%s)
 (( $(date +%s) - snapshot_epoch < 129600 ))
 jq -e '\''.format == 2 and .service == "mimibook.service" and .workspace_system == true and (.databases | length > 0)'\'' /var/lib/mimibook-backup/source/manifest.json >/dev/null
fi'
if [[ "$MODE" = check ]]; then tailscale ssh "root@$HOST" "$remote_check"; echo 'Buttercup backup check OK'; exit 0; fi
[[ "$CONFIRMATION" = buttercup ]] || { echo "apply requires exact confirmation: $0 apply buttercup" >&2; exit 2; }
command -v sops >/dev/null; command -v yq >/dev/null; command -v jq >/dev/null
[[ -s "$SECRETS" && -s "$DAISY_SECRETS" ]] || { echo 'missing encrypted backup secrets' >&2; exit 1; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT; chmod 0700 "$tmp"
sops -d "$SECRETS" >"$tmp/buttercup.yaml"
sops -d "$DAISY_SECRETS" >"$tmp/daisy.yaml"
password="$(yq -er '.backup.restic_password' "$tmp/buttercup.yaml")"
client_id="$(yq -er '.rclone.gdrive_capsule.client_id' "$tmp/daisy.yaml")"
client_secret="$(yq -er '.rclone.gdrive_capsule.client_secret' "$tmp/daisy.yaml")"
token="$(yq -er '.rclone.gdrive_capsule.token_json' "$tmp/daisy.yaml")"
root_folder_id="$(yq -er '.rclone.gdrive_capsule.root_folder_id' "$tmp/daisy.yaml")"
jq -e 'type == "object" and (.refresh_token | type == "string" and length > 0)' <<<"$token" >/dev/null
printf '%s\n' "$password" >"$tmp/password"
cat >"$tmp/rclone.conf" <<EOF
[gdrive_capsule]
type = drive
client_id = $client_id
client_secret = $client_secret
scope = drive
token = $token
root_folder_id = $root_folder_id
EOF
chmod 0600 "$tmp/password" "$tmp/rclone.conf"
install_remote() { local source="$1" destination="$2" mode="$3"; tailscale ssh "root@$HOST" "set -euo pipefail; tmp=\$(mktemp '${destination}.XXXXXX'); trap 'rm -f \"\$tmp\"' EXIT; cat >\"\$tmp\"; chmod '$mode' \"\$tmp\"; mv -f \"\$tmp\" '$destination'" <"$source"; }
tailscale ssh "root@$HOST" 'export DEBIAN_FRONTEND=noninteractive; apt-get update >/dev/null; apt-get install -y --no-install-recommends restic rclone sqlite3 jq python3 >/dev/null; install -d -m 0755 /usr/local/libexec /etc/mimibook; install -d -m 0700 /root/.config/restic /root/.config/rclone /var/lib/mimibook-backup'
install_remote "$tmp/password" /root/.config/restic/mimibook-password 0600
install_remote "$tmp/rclone.conf" /root/.config/rclone/rclone.conf 0600
install_remote "$BACKUP_DIR/prepare-backup-source.sh" /usr/local/libexec/mimibook-prepare-backup-source 0755
install_remote "$BACKUP_DIR/restic-backup.sh" /usr/local/libexec/mimibook-restic-backup 0755
install_remote "$BACKUP_DIR/validate-restored-backup.py" /usr/local/libexec/mimibook-validate-restored-backup 0755
install_remote "$BACKUP_DIR/mimibook-restic-backup.conf" /etc/mimibook/mimibook-restic-backup.conf 0644
install_remote "$BACKUP_DIR/mimibook-restic-backup.service" /etc/systemd/system/mimibook-restic-backup.service 0644
install_remote "$BACKUP_DIR/mimibook-restic-backup.timer" /etc/systemd/system/mimibook-restic-backup.timer 0644
tailscale ssh "root@$HOST" 'systemctl daemon-reload; systemctl enable --now mimibook-restic-backup.timer >/dev/null; systemctl is-active --quiet mimibook.service; systemctl is-active --quiet mimibook-restic-backup.timer'
echo 'Buttercup backup units converged; no backup was started.'

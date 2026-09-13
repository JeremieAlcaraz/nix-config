#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"; CONFIRM="${2:-}"; [[ "$MODE" =~ ^(dry-run|check|run|apply)$ ]] || exit 2
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"; DIR="$ROOT/hosts/jasmine/services/mimirelation/backup"; HOST=jasmine
SECRETS="${JASMINE_SECRETS_FILE:-$ROOT/hosts/jasmine/secrets/jasmine.yaml}"; DAISY="$ROOT/hosts/daisy/secrets/daisy.yaml"
echo 'Jasmine backup: /var/lib/mimirelation/pb_data → encrypted Restic rclone:gdrive_capsule:mimirelation'
[[ "$MODE" = dry-run ]] && { echo 'DRY RUN: no SSH, secret, unit, backup or restore mutation.'; exit 0; }
if [[ "$MODE" = check ]]; then tailscale ssh root@$HOST 'set -euo pipefail; systemctl is-enabled --quiet mimirelation-restic-backup.timer; systemctl is-active --quiet mimirelation-restic-backup.timer; if systemctl is-failed --quiet mimirelation-restic-backup.service; then systemctl status mimirelation-restic-backup.service --no-pager >&2 || true; journalctl -u mimirelation-restic-backup.service -n 100 --no-pager >&2 || true; exit 1; fi; test -s /var/lib/mimirelation-backup/last-success.json'; exit; fi
if [[ "$MODE" = run ]]; then
  [[ "$CONFIRM" = run-backup:jasmine ]] || { echo 'run requires exact confirmation: run-backup:jasmine' >&2; exit 2; }
  tailscale ssh root@$HOST 'set -euo pipefail; marker=/var/lib/mimirelation-backup/last-success.json; before=$(stat -c %Y "$marker" 2>/dev/null || echo 0); systemctl start mimirelation-restic-backup.service; test "$(systemctl show mimirelation-restic-backup.service -p Result --value)" = success; after=$(stat -c %Y "$marker"); test "$after" -gt "$before"; echo "MimiRelation backup retry completed successfully"'
  exit
fi
[[ "$CONFIRM" = jasmine ]] || { echo 'apply requires exact confirmation: jasmine' >&2; exit 2; }
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT; chmod 0700 "$tmp"
sops -d "$SECRETS" >"$tmp/jasmine.yaml"; sops -d "$DAISY" >"$tmp/daisy.yaml"
password=$(yq -er .backup.restic_password "$tmp/jasmine.yaml"); client=$(yq -er .rclone.gdrive_capsule.client_id "$tmp/daisy.yaml"); secret=$(yq -er .rclone.gdrive_capsule.client_secret "$tmp/daisy.yaml"); token=$(yq -er .rclone.gdrive_capsule.token_json "$tmp/daisy.yaml"); root_id=$(yq -er .rclone.gdrive_capsule.root_folder_id "$tmp/daisy.yaml")
printf '%s\n' "$password" >"$tmp/password"; cat >"$tmp/rclone.conf" <<EOF
[gdrive_capsule]
type = drive
client_id = $client
client_secret = $secret
scope = drive
token = $token
root_folder_id = $root_id
EOF
chmod 0600 "$tmp/password" "$tmp/rclone.conf"
install_remote(){ tailscale ssh root@$HOST "install -D -m '$3' /dev/stdin '$2'" <"$1"; }
tailscale ssh root@$HOST 'apt-get update >/dev/null; DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends restic rclone >/dev/null; install -d -m 0700 /root/.config/restic /root/.config/rclone /var/lib/mimirelation-backup; install -d -m 0755 /etc/mimirelation /usr/local/libexec'
install_remote "$tmp/password" /root/.config/restic/mimirelation-password 0600; install_remote "$tmp/rclone.conf" /root/.config/rclone/rclone.conf 0600
install_remote "$DIR/prepare-backup-source.sh" /usr/local/libexec/mimirelation-prepare-backup-source 0755; install_remote "$DIR/restic-backup.sh" /usr/local/libexec/mimirelation-restic-backup 0755
install_remote "$DIR/mimirelation-restic-backup.conf" /etc/mimirelation/mimirelation-restic-backup.conf 0644; install_remote "$DIR/mimirelation-restic-backup.service" /etc/systemd/system/mimirelation-restic-backup.service 0644; install_remote "$DIR/mimirelation-restic-backup.timer" /etc/systemd/system/mimirelation-restic-backup.timer 0644
tailscale ssh root@$HOST 'systemctl daemon-reload; systemctl enable --now mimirelation-restic-backup.timer >/dev/null'

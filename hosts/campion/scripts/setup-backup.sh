#!/usr/bin/env bash
# shellcheck disable=SC2016 # remote commands are evaluated intentionally on Campion.
# Converges the encrypted tsidp backup on Campion. Never starts a backup and
# never enables the timer: those are separate certification steps.
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in dry-run|apply) ;; *) echo "usage: $0 [dry-run|apply] [TSIDP-BACKUP-CAMPION]" >&2; exit 2 ;; esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
BACKUP_DIR="$ROOT/hosts/campion/services/tsidp/backup"
DAISY_SECRETS="$ROOT/hosts/daisy/secrets/daisy.yaml"
# Durable recovery source of the repository password (1Password, Personal vault).
RESTIC_PASSWORD_REF="op://Personal/campion-tsidp-restic-password/password"
RCLONE_VERSION=1.74.4
RCLONE_ARCHIVE="rclone-v${RCLONE_VERSION}-linux-amd64.zip"
RCLONE_SHA256=fe435e0c36228e7c2f116a8701f01127bb1f694005fc11d1f27186c8bca4115d

cat <<'PLAN'
Campion tsidp backup convergence plan
  live data:    /var/lib/tsidp (service kept running)
  staging:      /var/lib/tsidp-backup/source (stable checksummed copy)
  repository:   rclone:gdrive_capsule:tsidp (Restic encrypted, initialized if absent)
  schedule:     daily at 03:40 UTC + up to 10 minutes jitter
  retention:    7 daily / 4 weekly / 6 monthly
  credentials:  Restic password from 1Password; gdrive_capsule rclone remote from Daisy SOPS
  timer:        installed, NOT enabled before backup + restore certification
PLAN

if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: no SSH, credential read, package, unit, repository or backup operation was performed."
  exit 0
fi
[[ "$CONFIRMATION" == TSIDP-BACKUP-CAMPION ]] || { echo "apply requires exact confirmation TSIDP-BACKUP-CAMPION" >&2; exit 2; }
[[ -n "${TMUX:-}" ]] || { echo "apply requires the authenticated 1Password tmux session" >&2; exit 2; }
for tool in op sops yq jq curl unzip shasum; do command -v "$tool" >/dev/null || { echo "$tool is required" >&2; exit 1; }; done

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
chmod 0700 "$TMP_DIR"
umask 077

op read --account my.1password.eu "$RESTIC_PASSWORD_REF" > "$TMP_DIR/restic-password"
[[ "$(wc -c < "$TMP_DIR/restic-password" | tr -d ' ')" -ge 32 ]] || { echo "Restic password is too short" >&2; exit 1; }

sops -d "$DAISY_SECRETS" > "$TMP_DIR/daisy.yaml"
token_json="$(yq -er '.rclone.gdrive_capsule.token_json' "$TMP_DIR/daisy.yaml")"
jq -e 'type == "object" and (.refresh_token | type == "string" and length > 0)' <<<"$token_json" >/dev/null
cat > "$TMP_DIR/rclone.conf" <<EOF
[gdrive_capsule]
type = drive
client_id = $(yq -er '.rclone.gdrive_capsule.client_id' "$TMP_DIR/daisy.yaml")
client_secret = $(yq -er '.rclone.gdrive_capsule.client_secret' "$TMP_DIR/daisy.yaml")
scope = drive
token = $token_json
team_drive =
root_folder_id = $(yq -er '.rclone.gdrive_capsule.root_folder_id' "$TMP_DIR/daisy.yaml")
pacer_min_sleep = $(yq -er '.rclone.gdrive_capsule.pacer_min_sleep // "200ms"' "$TMP_DIR/daisy.yaml")
pacer_burst = $(yq -er '.rclone.gdrive_capsule.pacer_burst // 1' "$TMP_DIR/daisy.yaml")
EOF
rm -f "$TMP_DIR/daisy.yaml"

curl -fsSLo "$TMP_DIR/$RCLONE_ARCHIVE" "https://downloads.rclone.org/v${RCLONE_VERSION}/${RCLONE_ARCHIVE}"
printf '%s  %s\n' "$RCLONE_SHA256" "$TMP_DIR/$RCLONE_ARCHIVE" | shasum -a 256 -c >/dev/null
unzip -q "$TMP_DIR/$RCLONE_ARCHIVE" -d "$TMP_DIR/unpacked"
RCLONE_BINARY="$(find "$TMP_DIR/unpacked" -type f -name rclone -perm -u+x | head -1)"
[[ -n "$RCLONE_BINARY" ]]

remote() { ssh -o BatchMode=yes -o ConnectTimeout=10 root@campion "$@"; }
install_remote() {
  local source="$1" destination="$2" mode="$3"
  remote "set -euo pipefail; umask 077; tmp=\$(mktemp '${destination}.XXXXXX'); trap 'rm -f \"\$tmp\"' EXIT; cat >\"\$tmp\"; test -s \"\$tmp\"; chmod '$mode' \"\$tmp\"; mv -f \"\$tmp\" '$destination'; trap - EXIT" < "$source"
}

remote 'set -euo pipefail; test "$(hostname -s)" = campion; export DEBIAN_FRONTEND=noninteractive; apt-get update >/dev/null; apt-get install -y --no-install-recommends restic jq ca-certificates >/dev/null; install -d -m 0755 /usr/local/libexec /etc/tsidp-backup; install -d -m 0700 /var/lib/tsidp-backup /root/.cache/restic /root/.config/rclone /root/.config/restic'
# Preserve existing non-empty credentials; never silently replace a repository password.
if remote 'test -s /root/.config/restic/password'; then
  remote 'cat /root/.config/restic/password' | cmp -s - "$TMP_DIR/restic-password" || { echo "existing Restic password differs from 1Password; refusing" >&2; exit 1; }
else
  install_remote "$TMP_DIR/restic-password" /root/.config/restic/password 0600
fi
install_remote "$TMP_DIR/rclone.conf" /root/.config/rclone/rclone.conf 0600
install_remote "$RCLONE_BINARY" /usr/local/bin/rclone 0755
install_remote "$BACKUP_DIR/prepare-backup-source.sh" /usr/local/libexec/tsidp-prepare-backup-source 0755
install_remote "$BACKUP_DIR/restic-backup.sh" /usr/local/libexec/tsidp-restic-backup 0755
install_remote "$BACKUP_DIR/tsidp-restic-backup.env" /etc/tsidp-backup/tsidp-restic-backup.env 0644
install_remote "$BACKUP_DIR/tsidp-restic-backup.service" /etc/systemd/system/tsidp-restic-backup.service 0644
install_remote "$BACKUP_DIR/tsidp-restic-backup.timer" /etc/systemd/system/tsidp-restic-backup.timer 0644

remote 'bash -s' <<'REMOTE'
set -euo pipefail
systemctl daemon-reload
rclone version | sed -n 1p | grep -Fx 'rclone v1.74.4' >/dev/null
set -a; source /etc/tsidp-backup/tsidp-restic-backup.env; set +a
if timeout 120 rclone lsf gdrive_capsule:tsidp --files-only 2>/dev/null | grep -Fxq config; then
  restic snapshots --compact >/dev/null
  echo 'Existing tsidp repository opened with the 1Password password.'
else
  restic init >/dev/null
  echo 'tsidp Restic repository initialized.'
fi
systemctl is-active --quiet campion-tsidp
! systemctl is-enabled --quiet tsidp-restic-backup.timer
REMOTE
echo "Backup runtime converged without starting a backup or enabling the timer."

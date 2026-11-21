#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in
  dry-run)
    echo 'DRY RUN: restore the latest encrypted tsidp snapshot beneath /var/tmp on Campion, verify every checksum and JSON file, run a full repository check, then delete the plaintext restore. The restored identity is never started.'
    exit 0 ;;
  apply) [[ "$CONFIRMATION" == TSIDP-RESTORE-SMOKE-CAMPION ]] || { echo 'exact confirmation required: TSIDP-RESTORE-SMOKE-CAMPION' >&2; exit 2; } ;;
  *) echo "usage: $0 [dry-run|apply] [TSIDP-RESTORE-SMOKE-CAMPION]" >&2; exit 2 ;;
esac

ssh -o BatchMode=yes -o ConnectTimeout=10 root@campion 'bash -s' <<'REMOTE'
set -euo pipefail
umask 077
set -a
# shellcheck disable=SC1091
source /etc/tsidp-backup/tsidp-restic-backup.env
set +a
pid="$(systemctl show -p MainPID --value campion-tsidp)"
[[ "$pid" != 0 ]]
restore="$(mktemp -d /var/tmp/tsidp-restore-smoke.XXXXXX)"
trap 'rm -rf -- "$restore"' EXIT
snapshot="$(restic snapshots --latest 1 --host campion --tag tsidp --json | jq -er '.[0].id')"
restic restore "$snapshot" --target "$restore" --quiet
root="$restore$BACKUP_SOURCE"
(cd "$root/state" && sha256sum --quiet -c ../SHA256SUMS)
jq empty "$root/state/tailscaled.state"
test -s "$root/state/oidc-key.json" && jq empty "$root/state/oidc-key.json"
restic check --read-data-subset=100% >/dev/null
[[ "$(systemctl show -p MainPID --value campion-tsidp)" == "$pid" ]]
printf 'tsidp restore smoke passed for snapshot %s (%s files); production untouched, plaintext removed.\n' "${snapshot:0:12}" "$(wc -l < "$root/SHA256SUMS")"
REMOTE

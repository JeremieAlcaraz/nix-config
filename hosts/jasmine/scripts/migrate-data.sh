#!/usr/bin/env bash
set -euo pipefail

archive="${1:?usage: migrate-data.sh <validated-snapshot.tar.gz>}"
checksum="${archive}.sha256"
[[ -f "$archive" && -f "$checksum" ]] || { echo 'snapshot and checksum are required' >&2; exit 2; }
read -r expected_hash _ <"$checksum"
[[ "$expected_hash" =~ ^[0-9a-f]{64}$ ]] || { echo 'invalid snapshot checksum' >&2; exit 1; }
[[ "$(shasum -a 256 "$archive" | awk '{print $1}')" == "$expected_hash" ]] || { echo 'local snapshot checksum mismatch' >&2; exit 1; }

# The archive flows over Tailscale SSH and is never placed in Git or the Mutagen mirror.
# shellcheck disable=SC2016 # The quoted script is intentionally evaluated on Jasmine.
tar -C "$(dirname "$archive")" -czf - "$(basename "$archive")" "$(basename "$checksum")" | tailscale ssh root@jasmine 'set -euo pipefail
stage=$(mktemp -d /var/tmp/mimirelation-import.XXXXXX)
restore=""
previous=""
rollback=0
cleanup() {
  if [[ "$rollback" = 1 ]]; then
    systemctl stop mimirelation.service || true
    rm -rf /var/lib/mimirelation/pb_data
    [[ -z "$previous" || ! -d "$previous" ]] || mv "$previous" /var/lib/mimirelation/pb_data
    systemctl start mimirelation.service || true
  fi
  [[ -z "$restore" ]] || rm -rf "$restore"
  rm -rf "$stage"
}
trap cleanup EXIT
trap "echo MimiRelation import failed at remote line \$LINENO >&2" ERR

echo "Verifying transferred snapshot"
tar -xzf - -C "$stage"
archive=$(find "$stage" -maxdepth 1 -name "*.tar.gz" -type f -print -quit)
checksum="${archive}.sha256"
[[ -f "$archive" && -f "$checksum" ]]
expected_hash=$(head -c 64 "$checksum")
[[ ${#expected_hash} = 64 && "$expected_hash" != *[!0-9a-f]* ]]
printf "%s  %s\n" "$expected_hash" "$archive" | sha256sum -c - >/dev/null
/opt/infra/mimirelation/node/bin/node /srv/mimirelation/repo/scripts/validate-pocketbase-snapshot.mjs --archive "$archive" >/dev/null

echo "Preparing isolated import tree"
restore=$(mktemp -d /var/lib/mimirelation/.pb_data-import.XXXXXX)
tar -xzf "$archive" -C "$restore"
[[ -d "$restore/pb_data" && -s "$restore/pb_data/data.db" && -s "$restore/pb_data/auxiliary.db" ]]
chown -R mimirelation:mimirelation "$restore/pb_data"
chmod 0750 "$restore/pb_data"

echo "Switching PocketBase data with automatic rollback"
systemctl stop mimirelation.service
previous=/var/lib/mimirelation/.pb_data-pre-import
rm -rf "$previous"
[[ ! -e /var/lib/mimirelation/pb_data ]] || mv /var/lib/mimirelation/pb_data "$previous"
mv "$restore/pb_data" /var/lib/mimirelation/pb_data
rollback=1
systemctl start mimirelation.service
healthy=0
for _ in $(seq 1 60); do
  if curl -fsS --max-time 2 http://127.0.0.1:8170/api/health >/dev/null 2>&1; then healthy=1; break; fi
  sleep 1
done
[[ "$healthy" = 1 ]]
rollback=0
rm -rf "$previous"
printf "MimiRelation data import passed checksum and PocketBase health checks\n"
'

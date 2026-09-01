#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRM="${2:-}"
[[ "$MODE" == dry-run || "$MODE" == apply ]] || { echo "usage: $0 [dry-run|apply] [cosmos]" >&2; exit 2; }

cat <<EOF
Cosmos OSS pre-cutover snapshot
  mode: $MODE
  source: /opt/daisy-apps/oss/data
  output: /var/tmp/oss-pre-cutover-<timestamp>.tar.gz (+ SHA-256 sidecar)
  writers: stop oss.service + oss-ops.service, validate, then restart
  active data: never replaced
EOF

if [[ "$MODE" == dry-run ]]; then
  echo 'DRY RUN: no service, package, data, archive or runtime mutation.'
  exit 0
fi
[[ "$CONFIRM" == cosmos ]] || { echo 'apply requires exact confirmation: cosmos' >&2; exit 2; }

tailscale ssh root@cosmos 'bash -s' <<'REMOTE'
set -euo pipefail
SOURCE=/opt/daisy-apps/oss/data
PB=/opt/daisy-apps/oss/app/.bin/pocketbase
[[ -d "$SOURCE/pb_data" && -s "$SOURCE/pb_data/data.db" ]]
[[ -x "$PB" ]]
command -v sqlite3 >/dev/null
systemctl is-active --quiet oss.service
! systemctl is-active --quiet oss-live.service

work=$(mktemp -d /var/tmp/oss-pre-cutover-work.XXXXXX)
restore=$(mktemp -d /var/tmp/oss-pre-cutover-validate.XXXXXX)
restart=0
isolated_pid=""
cleanup() {
  [[ -z "$isolated_pid" ]] || { kill "$isolated_pid" 2>/dev/null || true; wait "$isolated_pid" 2>/dev/null || true; }
  rm -rf "$work" "$restore"
  if [[ "$restart" = 1 ]]; then
    systemctl start oss.service oss-ops.service || true
  fi
}
trap cleanup EXIT

systemctl stop oss.service oss-ops.service
restart=1
! ss -ltnH '( sport = :3010 )' | grep -q .
! ss -ltnH '( sport = :8788 )' | grep -q .

version=$($PB --version | awk '{print $NF}')
[[ "$version" == 0.38.1 ]]
sqlite3 "$SOURCE/pb_data/data.db" 'PRAGMA quick_check;' | grep -Fxq ok
if [[ -s "$SOURCE/pb_data/auxiliary.db" ]]; then
  sqlite3 "$SOURCE/pb_data/auxiliary.db" 'PRAGMA quick_check;' | grep -Fxq ok
fi

cp -a "$SOURCE" "$work/data"
file_count=$(find "$work/data" -type f | wc -l | tr -d ' ')
total_bytes=$(find "$work/data" -type f -exec stat -c %s {} + | awk '{s+=$1} END{print s+0}')
jq -n --arg created_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg pocketbase_version "$version" \
  --argjson file_count "$file_count" --argjson total_bytes "$total_bytes" \
  '{format:"oss-pre-cutover-snapshot/v1",created_at:$created_at,source:"/opt/daisy-apps/oss/data",pocketbase_version:$pocketbase_version,file_count:$file_count,total_bytes:$total_bytes}' \
  >"$work/manifest.json"

stamp=$(date -u +%Y%m%dT%H%M%SZ)
archive="/var/tmp/oss-pre-cutover-$stamp.tar.gz"
(umask 077; tar -C "$work" -czf "$archive" manifest.json data)
hash=$(sha256sum "$archive" | awk '{print $1}')
printf '%s  %s\n' "$hash" "$(basename "$archive")" >"$archive.sha256"
chmod 0600 "$archive" "$archive.sha256"

printf '%s  %s\n' "$hash" "$archive" | sha256sum -c - >/dev/null
tar -xzf "$archive" -C "$restore"
jq -e '.format=="oss-pre-cutover-snapshot/v1" and .pocketbase_version=="0.38.1" and .file_count>0 and .total_bytes>0' "$restore/manifest.json" >/dev/null
[[ "$(find "$restore/data" -type f | wc -l | tr -d ' ')" = "$file_count" ]]
[[ "$(find "$restore/data" -type f -exec stat -c %s {} + | awk '{s+=$1} END{print s+0}')" = "$total_bytes" ]]
sqlite3 "$restore/data/pb_data/data.db" 'PRAGMA quick_check;' | grep -Fxq ok
if [[ -s "$restore/data/pb_data/auxiliary.db" ]]; then
  sqlite3 "$restore/data/pb_data/auxiliary.db" 'PRAGMA quick_check;' | grep -Fxq ok
fi

! ss -ltnH '( sport = :18090 )' | grep -q .
"$PB" serve --dir "$restore/data/pb_data" --http 127.0.0.1:18090 --automigrate=false >"$restore/pocketbase.log" 2>&1 &
isolated_pid=$!
for _ in $(seq 1 30); do
  curl -fsS --max-time 2 http://127.0.0.1:18090/api/health >/dev/null 2>&1 && break
  sleep 1
done
curl -fsS --max-time 5 http://127.0.0.1:18090/api/health >/dev/null
kill "$isolated_pid"; wait "$isolated_pid" || true; isolated_pid=""

systemctl start oss.service oss-ops.service
restart=0
for _ in $(seq 1 60); do
  if curl -fsS --max-time 2 http://127.0.0.1:3010/api/health >/dev/null 2>&1 \
    && curl -fsS --max-time 2 http://127.0.0.1:8788/health >/dev/null 2>&1; then break; fi
  sleep 1
done
curl -fsS --max-time 5 http://127.0.0.1:3010/api/health >/dev/null
curl -fsS --max-time 5 http://127.0.0.1:8788/health >/dev/null
printf 'OSS pre-cutover snapshot validated archive=%s sha256=%s files=%s bytes=%s pocketbase=%s\n' "$archive" "$hash" "$file_count" "$total_bytes" "$version"
REMOTE

#!/usr/bin/env bash
set -euo pipefail

SERVICE=mimibook.service
LIVE_DATA=/var/lib/mimibook
DESTINATION=/var/lib/mimibook-backup/source

[[ -d "$LIVE_DATA" ]] || { echo "missing Mimibook state: $LIVE_DATA" >&2; exit 1; }
systemctl is-active --quiet "$SERVICE" || { echo "Mimibook is not active" >&2; exit 1; }

restart_required=0
cleanup() {
  if [[ "$restart_required" = 1 ]]; then
    systemctl start "$SERVICE" || true
  fi
}
trap cleanup EXIT

systemctl stop "$SERVICE"
restart_required=1

work="$(mktemp -d "${DESTINATION}.tmp.XXXXXX")"
cleanup_work() { rm -rf "$work"; }
trap 'cleanup_work; cleanup' EXIT
install -d -m 0700 -o root -g root "$work"

shopt -s nullglob
sqlite_files=("$LIVE_DATA"/*.sqlite)
((${#sqlite_files[@]} > 0)) || { echo "no Review Core SQLite state found" >&2; exit 1; }
for database in "${sqlite_files[@]}"; do
  name="$(basename "$database")"
  sqlite3 "$database" "PRAGMA wal_checkpoint(TRUNCATE); PRAGMA integrity_check;" | tail -n1 | grep -Fxq ok
  install -m 0600 -o root -g root "$database" "$work/$name"
done

cat >"$work/manifest.json" <<EOF
{"format":1,"service":"$SERVICE","databases":[$(printf '"%s",' "${sqlite_files[@]##*/}" | sed 's/,$//')]}
EOF
chmod 0600 "$work/manifest.json"
install -d -m 0700 -o root -g root "$(dirname "$DESTINATION")"
rm -rf "${DESTINATION}.previous"
[[ ! -e "$DESTINATION" ]] || mv "$DESTINATION" "${DESTINATION}.previous"
mv "$work" "$DESTINATION"
rm -rf "${DESTINATION}.previous"

systemctl start "$SERVICE"
restart_required=0
systemctl is-active --quiet "$SERVICE"
trap - EXIT
printf 'prepared Mimibook SQLite backup source\n'

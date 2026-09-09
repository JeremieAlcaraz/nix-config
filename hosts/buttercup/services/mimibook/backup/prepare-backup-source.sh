#!/usr/bin/env bash
set -euo pipefail

SERVICE=mimibook.service
CONTROLLER=mimibook-workspace-controller.service
LIVE_DATA=/var/lib/mimibook
CONTROLLER_STATE=/var/lib/mimibook-workspaces
GIT_DATA=/srv/mimibook/git
WORKSPACE_DATA=/srv/mimibook/workspaces
DESTINATION=/var/lib/mimibook-backup/source

[[ -d "$LIVE_DATA" ]] || { echo "missing Mimibook state: $LIVE_DATA" >&2; exit 1; }
systemctl is-active --quiet "$SERVICE" || { echo "Mimibook is not active" >&2; exit 1; }

restart_required=0
controller_restart_required=0
cleanup() {
  if [[ "$controller_restart_required" = 1 ]]; then
    systemctl start "$CONTROLLER" || true
  fi
  if [[ "$restart_required" = 1 ]]; then
    systemctl start "$SERVICE" || true
  fi
}
trap cleanup EXIT

systemctl stop "$SERVICE"
restart_required=1
if systemctl is-active --quiet "$CONTROLLER"; then
  systemctl stop "$CONTROLLER"
  controller_restart_required=1
fi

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

workspace_payload=false
if [[ -d "$GIT_DATA/mimibook.git" && -d "$WORKSPACE_DATA" && -d "$CONTROLLER_STATE" ]]; then
  install -d -m 0700 -o root -g root "$work/workspace-system"
  cp -a "$GIT_DATA" "$work/workspace-system/git"
  cp -a "$WORKSPACE_DATA" "$work/workspace-system/workspaces"
  cp -a "$CONTROLLER_STATE" "$work/workspace-system/controller-state"
  workspace_payload=true
fi

cat >"$work/manifest.json" <<EOF
{"format":2,"service":"$SERVICE","databases":[$(printf '"%s",' "${sqlite_files[@]##*/}" | sed 's/,$//')],"workspace_system":$workspace_payload}
EOF
chmod 0600 "$work/manifest.json"
install -d -m 0700 -o root -g root "$(dirname "$DESTINATION")"
rm -rf "${DESTINATION}.previous"
[[ ! -e "$DESTINATION" ]] || mv "$DESTINATION" "${DESTINATION}.previous"
mv "$work" "$DESTINATION"
rm -rf "${DESTINATION}.previous"

if [[ "$controller_restart_required" = 1 ]]; then
  systemctl start "$CONTROLLER"
  controller_restart_required=0
  systemctl is-active --quiet "$CONTROLLER"
fi
systemctl start "$SERVICE"
restart_required=0
systemctl is-active --quiet "$SERVICE"
trap - EXIT
printf 'prepared Mimibook SQLite and proposal-workspace backup source\n'

#!/usr/bin/env bash
set -euo pipefail

stage="${1:?staging directory required}"
stamp="${2:?timestamp required}"
[[ "$stage" == /var/tmp/mimihome-data-import.* && "$stamp" =~ ^[0-9]{8}T[0-9]{6}Z$ ]]
rollback_root="/var/lib/mimihome/import-rollbacks/$stamp"
live=/var/lib/mimihome/pocketbase
promoted=0
restart_required=0
cleanup() {
  rc=$?
  if [[ "$rc" != 0 && "$promoted" == 1 ]]; then
    systemctl stop mimihome.service >/dev/null 2>&1 || true
    rm -rf "$live.failed"
    [[ ! -e "$live" ]] || mv "$live" "$live.failed"
    mv "$rollback_root/pocketbase" "$live"
    rm -f /var/lib/mimihome/manifest.json
    if [[ -f "$rollback_root/manifest.json" ]]; then mv "$rollback_root/manifest.json" /var/lib/mimihome/manifest.json; fi
    chown -R mimihome:mimihome "$live"
  fi
  if [[ "$restart_required" == 1 ]]; then systemctl start mimihome.service >/dev/null 2>&1 || true; fi
  rm -rf "$stage"
  exit "$rc"
}
trap cleanup EXIT

(cd "$stage" && sha256sum -c source.tar.gz.sha256)
mkdir "$stage/extracted"
tar -xzf "$stage/source.tar.gz" -C "$stage/extracted"
"$stage/validate-restored-backup.py" "$stage/extracted/source" >/dev/null
systemctl is-active --quiet mimihome.service
install -d -m 0700 -o root -g root "$(dirname "$rollback_root")"
[[ ! -e "$rollback_root" ]]
systemctl stop mimihome.service
restart_required=1
if pgrep -u mimihome -f 'pocketbase serve' >/dev/null; then
  echo "PocketBase writer remained active after service stop" >&2
  exit 1
fi
install -d -m 0700 -o root -g root "$rollback_root"
mv "$live" "$rollback_root/pocketbase"
[[ ! -f /var/lib/mimihome/manifest.json ]] || mv /var/lib/mimihome/manifest.json "$rollback_root/manifest.json"
promoted=1
mv "$stage/extracted/source/pocketbase" "$live"
install -m 0600 -o root -g root "$stage/extracted/source/manifest.json" /var/lib/mimihome/manifest.json
chown -R mimihome:mimihome "$live"
chmod 0700 "$live"
"$stage/validate-restored-backup.py" /var/lib/mimihome >/dev/null
systemctl start mimihome.service
healthy=0
for _ in $(seq 1 90); do
  if /opt/infra/mimihome/check-runtime.sh >/dev/null 2>&1; then healthy=1; break; fi
  sleep 1
done
[[ "$healthy" == 1 ]]
restart_required=0
promoted=0
printf 'Mimihome data import validated; rollback retained at %s\n' "$rollback_root"
trap - EXIT
rm -rf "$stage"

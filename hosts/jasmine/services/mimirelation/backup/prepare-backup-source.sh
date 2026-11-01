#!/usr/bin/env bash
set -euo pipefail
SERVICE=mimirelation.service
SOURCE=/var/lib/mimirelation/pb_data
DEST=/var/lib/mimirelation-backup/source
REPO=$(systemctl show "$SERVICE" --property=WorkingDirectory --value)
case "$REPO" in
  /srv/mimirelation/repo|/srv/jasmine-pi-dev/repo|/srv/mimirelation-dev/repo|/srv/mimirelation-dev/mimirelation) ;;
  *) echo 'unsupported MimiRelation source directory' >&2; exit 1 ;;
esac
systemctl is-active --quiet "$SERVICE"
[[ -s "$SOURCE/data.db" && -s "$SOURCE/auxiliary.db" ]]
work=$(mktemp -d /var/lib/mimirelation-backup/.source.XXXXXX)
cleanup(){ systemctl start "$SERVICE" || true; rm -rf "$work"; }
trap cleanup EXIT
systemctl stop "$SERVICE"
env POCKETBASE_DATA_DIR="$SOURCE" COPYFILE_DISABLE=1 \
  /opt/infra/mimirelation/node/bin/node "$REPO/scripts/snapshot-pocketbase.mjs" \
  --confirm-stopped --output "$work/mimirelation-pocketbase.tar.gz" >/dev/null
/opt/infra/mimirelation/node/bin/node \
  "$REPO/scripts/validate-pocketbase-snapshot.mjs" --archive "$work/mimirelation-pocketbase.tar.gz" >/dev/null
systemctl start "$SERVICE"
for _ in $(seq 1 60); do curl -fsS --max-time 2 http://127.0.0.1:8170/api/health >/dev/null 2>&1 && break; sleep 1; done
curl -fsS --max-time 5 http://127.0.0.1:8170/api/health >/dev/null
chown -R root:root "$work"; chmod -R go-rwx "$work"
rm -rf "${DEST}.previous"; [[ ! -e "$DEST" ]] || mv "$DEST" "${DEST}.previous"; mv "$work" "$DEST"; rm -rf "${DEST}.previous"
trap - EXIT

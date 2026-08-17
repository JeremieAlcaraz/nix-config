#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
"$ROOT/check-prerequisites.sh"

marker=/srv/j12zcontent/repo/.CONTENT_DEV_MUTAGEN_MIRROR
[[ -r "$marker" ]] || { echo "missing runtime mirror marker: $marker" >&2; exit 1; }
[[ "$(stat -c '%U:%G:%a' "$marker")" == root:contentdev:444 ]] || {
  echo "unsafe runtime mirror marker ownership or mode" >&2
  exit 1
}

for file in /etc/content-dev/content-dev.conf /etc/systemd/system/content-dev.service; do
  [[ -r "$file" ]] || { echo "missing runtime declaration: $file" >&2; exit 1; }
done
systemctl is-enabled --quiet content-dev.service
systemctl is-active --quiet content-dev.service
[[ "$(systemctl show content-dev.service -p User --value)" == contentdev ]]

for file in \
  /srv/j12zcontent/repo/apps/kiwifs/ui/node_modules/.package-lock.json \
  /srv/j12zcontent/repo/apps/kiwifs/ui/dist/index.html \
  /var/lib/content-dev/npm-lock.sha256; do
  [[ -r "$file" ]] || { echo "missing derived runtime artifact: $file" >&2; exit 1; }
done
[[ "$(cat /var/lib/content-dev/npm-lock.sha256)" == "$(sha256sum /srv/j12zcontent/repo/apps/kiwifs/ui/package-lock.json | awk '{print $1}')" ]] || {
  echo "npm dependency stamp does not match package-lock.json" >&2
  exit 1
}

tailscale_ip="$(tailscale ip -4 | head -1)"
curl --fail --silent --show-error --output /dev/null http://127.0.0.1:3333/health
curl --fail --silent --show-error --output /dev/null "http://$tailscale_ip:5174/"
curl --fail --silent --show-error --output /dev/null "http://$tailscale_ip:5174/health"

listeners="$(ss -H -ltn)"
grep -Fq '127.0.0.1:3333' <<<"$listeners" || { echo "backend is not loopback-only" >&2; exit 1; }
grep -Fq "$tailscale_ip:5174" <<<"$listeners" || { echo "Vite is not bound to the Tailscale address" >&2; exit 1; }
if grep -Eq '(^|[[:space:]])(0\.0\.0\.0|\*):(3333|5174)([[:space:]]|$)' <<<"$listeners"; then
  echo "content-dev listener exposed on a wildcard address" >&2
  exit 1
fi

for process in process-compose air vite; do
  pgrep -u contentdev -f "$process" >/dev/null || { echo "missing runtime process: $process" >&2; exit 1; }
done

if systemctl --failed --no-legend | grep -q .; then
  systemctl --failed --no-pager >&2
  exit 1
fi

printf 'content-dev runtime check OK: UI http://host.tailnet.example:5174\n'

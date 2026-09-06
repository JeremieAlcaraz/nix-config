#!/usr/bin/env bash
set -euo pipefail

# The quoted variables intentionally expand in the remote shell.
# shellcheck disable=SC2016
tailscale ssh root@bluebell '
  set -euo pipefail
  test -d /srv/j12zcontent/repo/content
  test -r /srv/j12zcontent/repo/.CONTENT_MUTAGEN_MIRROR
  test "$(stat -c "%U:%G:%a" /srv/j12zcontent/repo/.CONTENT_MUTAGEN_MIRROR)" = root:contentdev:444
  systemctl stop content.service 2>/dev/null || true
  systemctl disable content.service 2>/dev/null || true
  install -m 0444 -o root -g contentdev /dev/null /srv/j12zcontent/repo/.CONTENT_DEV_MUTAGEN_MIRROR
  systemctl enable --now content-dev.service
  for _ in $(seq 1 120); do
    if systemctl is-active --quiet content-dev.service \
      && curl --fail --silent --output /dev/null http://127.0.0.1:3333/health \
      && curl --fail --silent --output /dev/null http://127.0.0.1:5174/health; then
      echo "Bluebell rollback runtime recovered"
      exit 0
    fi
    sleep 1
  done
  systemctl status content-dev.service --no-pager >&2 || true
  exit 1
'

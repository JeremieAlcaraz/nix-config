#!/bin/sh
set -eu
# Every active TUIOS SSH link updates the stable forwarded-agent path. No key is copied.
install -d -m 0700 /run/jasmine-pi-dev
if [ -n "${SSH_AUTH_SOCK:-}" ] && [ -S "$SSH_AUTH_SOCK" ]; then
  ln -sfn "$SSH_AUTH_SOCK" /run/jasmine-pi-dev/ssh-agent.sock
fi
if [ "${1:-}" = --keep-forwarding ]; then
  exec /usr/bin/sleep infinity
fi
exec /root/.local/bin/tuios "$@"

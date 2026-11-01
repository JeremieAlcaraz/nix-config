#!/bin/sh
set -eu
# Every active TUIOS SSH link updates the stable forwarded-agent path. No key is copied.
install -d -m 0700 /run/mimirelation-dev
if [ -n "${SSH_AUTH_SOCK:-}" ] && [ -S "$SSH_AUTH_SOCK" ]; then
  ln -sfn "$SSH_AUTH_SOCK" /run/mimirelation-dev/ssh-agent.sock
fi
if [ "${1:-}" = --keep-forwarding ]; then
  # One forwarding session per Mac: retire the previous one, whose client is gone.
  pidfile=/run/mimirelation-dev/keep-forwarding.pid
  old=$(cat "$pidfile" 2>/dev/null || true)
  if [ -n "$old" ] && [ "$old" != "$PPID" ] && grep -aq -- '--keep-forwarding' "/proc/$old/cmdline" 2>/dev/null; then
    kill "$old" 2>/dev/null || true
  fi
  echo "$PPID" > "$pidfile"
  # Exit with the session instead of lingering as an orphan like sleep infinity.
  while kill -0 "$PPID" 2>/dev/null; do /usr/bin/sleep 30; done
  exit 0
fi
exec /root/.local/bin/tuios "$@"

#!/usr/bin/env bash
set -euo pipefail

export HOME=/var/lib/browser-platform
export USER=browser
export LOGNAME=browser
export DISPLAY=:0
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_CACHE_HOME="$HOME/.cache"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_RUNTIME_DIR=/run/browser-platform

profile=/var/lib/browser-platform/profiles/scraping
if [[ ! -f "$profile/Local State" || ! -d "$profile/Default" ]]; then
  echo "Canonical scraping profile missing or incomplete; restore it before starting Chrome." >&2
  exit 1
fi

/usr/bin/google-chrome-stable \
  --user-data-dir="$profile" \
  --password-store=gnome-libsecret \
  --remote-debugging-address=127.0.0.1 \
  --remote-debugging-port=9222 \
  --no-first-run \
  --no-default-browser-check \
  --disable-background-mode \
  --hide-crash-restore-bubble \
  --restore-last-session \
  --start-maximized &
chrome_pid=$!

for _ in $(seq 1 60); do
  window_id="$(/usr/bin/wmctrl -lx 2>/dev/null | awk 'tolower($0) ~ /google-chrome/ {print $1; exit}')"
  if [[ -n "$window_id" ]]; then
    /usr/bin/wmctrl -ir "$window_id" -b add,maximized_vert,maximized_horz || true
    break
  fi
  sleep 1
done

wait "$chrome_pid"

#!/usr/bin/env bash
set -euo pipefail

export HOME=/var/lib/browser-platform
export USER=browser
export LOGNAME=browser
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_CACHE_HOME="$HOME/.cache"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_RUNTIME_DIR=/run/browser-platform

keyring_password="$(cat /etc/browser-platform/keyring-password)"
keyring_environment="$(printf '%s' "$keyring_password" | /usr/bin/gnome-keyring-daemon --unlock --components=secrets,pkcs11 2>/dev/null || true)"
unset keyring_password
if [[ -n "$keyring_environment" ]]; then
  eval "$keyring_environment"
  export GNOME_KEYRING_CONTROL
fi

(
  for _ in $(seq 1 60); do
    if /usr/bin/xdpyinfo -display :0 >/dev/null 2>&1; then
      exec /usr/local/libexec/browser-platform/start-chrome.sh
    fi
    sleep 1
  done
  echo "display :0 did not become ready for Chrome" >&2
  exit 1
) &

exec /usr/bin/startxfce4

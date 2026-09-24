#!/usr/bin/env bash
set -euo pipefail

export HOME=/var/lib/browser-platform
export USER=browser
export LOGNAME=browser
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_CACHE_HOME="$HOME/.cache"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_RUNTIME_DIR=/run/browser-platform

install -d -m 0700 "$HOME/.vnc" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME" "$XDG_RUNTIME_DIR"
rm -f /tmp/.X0-lock /tmp/.X11-unix/X0

exec /usr/bin/kasmvncserver :0 \
  -fg \
  -geometry 1920x1080 \
  -depth 24 \
  -xstartup /usr/local/libexec/browser-platform/xstartup.sh

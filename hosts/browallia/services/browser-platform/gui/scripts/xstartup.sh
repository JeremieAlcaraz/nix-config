#!/usr/bin/env bash
set -euo pipefail

unset SESSION_MANAGER
unset DBUS_SESSION_BUS_ADDRESS
export HOME=/var/lib/browser-platform
export USER=browser
export LOGNAME=browser
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_CACHE_HOME="$HOME/.cache"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_RUNTIME_DIR=/run/browser-platform

exec /usr/bin/dbus-run-session -- /usr/local/libexec/browser-platform/session.sh

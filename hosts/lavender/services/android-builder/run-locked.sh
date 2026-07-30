#!/usr/bin/env bash
set -euo pipefail

[[ $# -gt 0 ]] || { echo "Usage: run-locked.sh COMMAND [ARG ...]" >&2; exit 2; }
install -d -m 0755 /run/lock
exec flock --close --nonblock /run/lock/android-builder.lock "$@"

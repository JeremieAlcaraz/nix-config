#!/usr/bin/env bash
set -euo pipefail

APP_NAME="APP_NAME"
APP_PORT="${APP_PORT:-APP_PORT}"

curl -fsS "http://127.0.0.1:${APP_PORT}/" >/dev/null
printf '%s check OK on port %s\n' "${APP_NAME}" "${APP_PORT}"

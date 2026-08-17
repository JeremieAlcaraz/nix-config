#!/usr/bin/env bash
set -euo pipefail

APP_DIR="${CONTENT_APP_DIR:-/opt/daisy-apps/content}"
SERVE_ROOT_DIR="${CONTENT_SERVE_ROOT_DIR:-${APP_DIR}/serve-root}"
PREVIOUS_LINK="${CONTENT_PREVIOUS_LINK:-${APP_DIR}/serve-root-previous}"
SERVICE_NAME="${CONTENT_SERVICE_NAME:-content.service}"

previous="$(readlink -f "$PREVIOUS_LINK" 2>/dev/null || true)"
if [[ -z "$previous" || ! -d "$previous" ]]; then
  echo "no previous content release is available" >&2
  exit 1
fi
python3 - "$previous" "$SERVE_ROOT_DIR" <<'PYLINK'
import os, sys

target, link = sys.argv[1:]
tmp = f"{link}.tmp.{os.getpid()}"
try:
    os.unlink(tmp)
except FileNotFoundError:
    pass
os.symlink(target, tmp)
os.replace(tmp, link)
PYLINK
systemctl restart "$SERVICE_NAME"
curl -m 12 -fsS http://127.0.0.1:3011/api/kiwi/tree >/dev/null
printf 'content rollback active: %s\n' "$(tr -d '\n' < "$SERVE_ROOT_DIR/.content-published-head")"

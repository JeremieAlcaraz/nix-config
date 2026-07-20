#!/usr/bin/env bash
set -euo pipefail
APP_DIR="${CONTENT_APP_DIR:-/opt/daisy-apps/content}"
SRC="${APP_DIR}/backup-source"
rm -rf "${SRC}.tmp"
mkdir -p "${SRC}.tmp"
rsync -a --delete "${APP_DIR}/serve-root/" "${SRC}.tmp/serve-root/"
rsync -a --delete "${APP_DIR}/kiwi-state/" "${SRC}.tmp/kiwi-state/"
rsync -a --delete "${APP_DIR}/surreal/" "${SRC}.tmp/surreal/"
mkdir -p "${SRC}.tmp/metadata"
if [ -d "${APP_DIR}/knowledge/.git" ]; then
  git -C "${APP_DIR}/knowledge" rev-parse HEAD > "${SRC}.tmp/metadata/content-head.txt"
  git -C "${APP_DIR}/knowledge" rev-parse --abbrev-ref HEAD > "${SRC}.tmp/metadata/content-branch.txt"
fi
date -u +%Y-%m-%dT%H:%M:%SZ > "${SRC}.tmp/metadata/prepared-at.txt"
rm -rf "${SRC}"
mv "${SRC}.tmp" "${SRC}"

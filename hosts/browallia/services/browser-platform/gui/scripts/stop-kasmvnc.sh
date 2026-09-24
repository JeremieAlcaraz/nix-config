#!/usr/bin/env bash
set -euo pipefail

export HOME=/var/lib/browser-platform
chrome_pid="$(pgrep -u browser -f 'chrome --user-data-dir=/var/lib/browser-platform/profiles/scraping' | head -1 || true)"
if [[ -n "$chrome_pid" ]]; then
  kill -TERM "$chrome_pid" 2>/dev/null || true
  for _ in $(seq 1 50); do
    kill -0 "$chrome_pid" 2>/dev/null || break
    sleep 0.1
  done
fi

/usr/bin/kasmvncserver -kill :0 >/dev/null 2>&1 || true

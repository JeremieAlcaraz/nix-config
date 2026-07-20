#!/usr/bin/env bash
set -euo pipefail

MIN_AVAILABLE_BYTES="${MIN_AVAILABLE_BYTES:-6442450944}" # 6 GiB
MIN_AVAILABLE_HUMAN="${MIN_AVAILABLE_HUMAN:-6g}"

available_kib="$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)"
available_bytes="$((available_kib * 1024))"

if (( available_bytes < MIN_AVAILABLE_BYTES )); then
  echo "[ERROR] MemAvailable=${available_bytes} bytes, expected at least ${MIN_AVAILABLE_HUMAN} (${MIN_AVAILABLE_BYTES} bytes)" >&2
  exit 1
fi

echo "[OK] MemAvailable=${available_bytes} bytes >= ${MIN_AVAILABLE_HUMAN}"

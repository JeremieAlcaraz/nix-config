#!/usr/bin/env bash
set -euo pipefail

MIN_MEMORY_BYTES="${MIN_MEMORY_BYTES:-6442450944}" # 6 GiB
MIN_DISK_BYTES="${MIN_DISK_BYTES:-42949672960}"   # 40 GiB

available_kib="$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)"
available_memory="$((available_kib * 1024))"
available_disk="$(df --output=avail -B1 /var/lib/android-builder | awk 'NR == 2 {print $1}')"

(( available_memory >= MIN_MEMORY_BYTES )) || {
  echo "insufficient available memory: $available_memory bytes" >&2
  exit 1
}
(( available_disk >= MIN_DISK_BYTES )) || {
  echo "insufficient available disk: $available_disk bytes" >&2
  exit 1
}

printf 'capacity OK: memory=%s bytes disk=%s bytes\n' "$available_memory" "$available_disk"

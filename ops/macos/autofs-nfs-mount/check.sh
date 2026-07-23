#!/usr/bin/env bash
set -euo pipefail

[[ $# -eq 2 ]] || {
  echo "Usage: check.sh <name> <mount-point>" >&2
  exit 2
}

name="$1"
mount_point="$2"
map_name="auto_${name}"
map_file="/etc/${map_name}"

printf 'Master entry: '
if awk -v map="$map_name" '$1 == "/-" && $2 == map { found=1 } END { exit !found }' /etc/auto_master; then
  echo present
else
  echo absent
fi

printf 'Map file: '
[[ -f "$map_file" ]] && echo present || echo absent

printf 'Mount: '
mount | grep -F " on ${mount_point} " || echo not-mounted

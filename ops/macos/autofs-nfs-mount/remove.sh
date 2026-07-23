#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: sudo remove.sh <name> [mount-point]

Removes the live autofs declaration while leaving this reusable infra helper in Git.
Example for the retired Poppy share:
  sudo remove.sh nfs_vm ~/poppy-storage
EOF
}

[[ $# -ge 1 && $# -le 2 ]] || { usage >&2; exit 2; }
[[ ${EUID} -eq 0 ]] || { echo "Run as root (sudo)." >&2; exit 1; }

name="$1"
mount_point="${2:-}"
[[ "$name" =~ ^[a-z0-9_]+$ ]] || { echo "Invalid name: $name" >&2; exit 2; }
[[ -z "$mount_point" || "$mount_point" == /* ]] || { echo "Mount point must be absolute." >&2; exit 2; }

map_name="auto_${name}"
map_file="/etc/${map_name}"
master_file="/etc/auto_master"
marker="infra-autofs-nfs:${name}"
stamp="$(date +%Y%m%d-%H%M%S)"

cp -p "$master_file" "${master_file}.bak.${stamp}"
[[ ! -e "$map_file" ]] || cp -p "$map_file" "${map_file}.bak.${stamp}"

awk -v map="$map_name" -v marker="$marker" '
  index($0, marker) { next }
  $1 == "/-" && $2 == map { next }
  { print }
' "$master_file" > "${master_file}.tmp"
install -o root -g wheel -m 0644 "${master_file}.tmp" "$master_file"
rm -f "${master_file}.tmp" "$map_file"

automount -vc

if [[ -n "$mount_point" ]]; then
  umount "$mount_point" 2>/dev/null || diskutil unmount "$mount_point" >/dev/null 2>&1 || true
  rmdir "$mount_point" 2>/dev/null || true
fi

echo "Removed live autofs map ${map_name}."

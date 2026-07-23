#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: sudo install.sh <name> <mount-point> <nfs-source>

Example:
  sudo install.sh archive /Users/alice/archive nas:/srv/archive
EOF
}

[[ $# -eq 3 ]] || { usage >&2; exit 2; }
[[ ${EUID} -eq 0 ]] || { echo "Run as root (sudo)." >&2; exit 1; }

name="$1"
mount_point="$2"
nfs_source="$3"

[[ "$name" =~ ^[a-z0-9_]+$ ]] || { echo "Invalid name: $name" >&2; exit 2; }
[[ "$mount_point" == /* ]] || { echo "Mount point must be absolute." >&2; exit 2; }
[[ "$nfs_source" == *:* ]] || { echo "NFS source must look like host:/path." >&2; exit 2; }

map_name="auto_${name}"
map_file="/etc/${map_name}"
master_file="/etc/auto_master"
marker="infra-autofs-nfs:${name}"
stamp="$(date +%Y%m%d-%H%M%S)"

cp -p "$master_file" "${master_file}.bak.${stamp}"
[[ ! -e "$map_file" ]] || cp -p "$map_file" "${map_file}.bak.${stamp}"

# Replace only the entry for this map. Other autofs declarations are preserved.
awk -v map="$map_name" -v marker="$marker" '
  index($0, marker) { next }
  $1 == "/-" && $2 == map { next }
  { print }
' "$master_file" > "${master_file}.tmp"
printf '/- %s -nosuid # %s\n' "$map_name" "$marker" >> "${master_file}.tmp"
install -o root -g wheel -m 0644 "${master_file}.tmp" "$master_file"
rm -f "${master_file}.tmp"

printf '%s -fstype=nfs,nfc,soft,intr,tcp,resvport,vers=4,timeo=30,retrans=3 %s\n' \
  "$mount_point" "$nfs_source" > "${map_file}.tmp"
install -o root -g wheel -m 0644 "${map_file}.tmp" "$map_file"
rm -f "${map_file}.tmp"

mkdir -p "$mount_point"
automount -vc

echo "Installed ${nfs_source} -> ${mount_point} through ${map_name}."

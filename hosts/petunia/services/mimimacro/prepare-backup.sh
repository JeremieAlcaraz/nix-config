#!/usr/bin/env bash
set -euo pipefail

source_dir=/var/lib/mimimacro-backup/source
bundle="$source_dir/mimimacro-state.tar.gz"
install -d -m 0700 -o root -g root "$source_dir"
tmp=$(mktemp "$source_dir/.mimimacro-state.XXXXXX.tar.gz")
rm -f "$tmp"
was_active=0
cleanup() {
  rm -f "$tmp"
  if [[ "$was_active" == 1 ]]; then systemctl start mimimacro.service >/dev/null 2>&1 || true; fi
}
trap cleanup EXIT
if systemctl is-active --quiet mimimacro.service; then
  systemctl stop mimimacro.service
  was_active=1
fi
/opt/mimimacro/ops/state-bundle.py export /var/lib/mimimacro "$tmp"
/opt/mimimacro/ops/state-bundle.py verify "$tmp" >/dev/null
chmod 0600 "$tmp"
mv -f "$tmp" "$bundle"
if [[ "$was_active" == 1 ]]; then
  systemctl start mimimacro.service
  was_active=0
fi
trap - EXIT
printf '%s\n' 'Prepared verified secret-free MimiMacro state bundle for encrypted backup.'

#!/usr/bin/env bash
# Converge only the Debian Git prerequisite. The workspace and app remain separate.
set -euo pipefail
case "${1:-dry-run}" in
  dry-run)
    echo 'begonia: ensure the Debian 12 git package is installed (Debian APT, no recommends); no SSH or changes in dry-run.'
    exit 0 ;;
  apply) ;;
  *) echo 'usage: apply.sh [dry-run|apply]' >&2; exit 2 ;;
esac

exec ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o ForwardAgent=no \
  -o ConnectTimeout=10 root@begonia 'bash -s' <<'REMOTE'
set -euo pipefail
[[ $(hostname -s) == begonia && $(id -u) == 0 ]]
. /etc/os-release
[[ $ID == debian && $VERSION_ID == 12 ]]
is_installed() {
  [[ $(dpkg-query -W -f='${Status}' git 2>/dev/null) == 'install ok installed' ]] && [[ -x /usr/bin/git ]]
}
if is_installed; then
  echo 'Git already installed; no changes.'
else
  export DEBIAN_FRONTEND=noninteractive
  apt-get update
  apt-get install -y --no-install-recommends --no-upgrade git
fi
is_installed
/usr/bin/git --version
REMOTE

#!/usr/bin/env bash
# Run from the infra controller. Fixed host, no secrets, no app data transferred.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
case ${1:-plan} in
plan) echo 'Begonia: install pinned Process Compose 1.116.0 + PocketBase 0.39.10; run loopback-only service. Never adopt existing unmanaged data.'; exit;;
check) exec ssh -o BatchMode=yes -o StrictHostKeyChecking=yes root@begonia 'bash -s' < "$here/check.sh";;
apply) ;;
*) exit 2;;
esac
remote=(ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o ForwardAgent=no root@begonia)
stage=$("${remote[@]}" 'test "$(hostname -s)" = begonia && mktemp -d /var/tmp/mimicompo-runtime.XXXXXXXX')
[[ $stage =~ ^/var/tmp/mimicompo-runtime\.[a-zA-Z0-9]+$ ]]
trap '"${remote[@]}" "rm -rf -- $stage"' EXIT
tar -C "$here" -cf - process-compose.yaml mimicompo.service install.sh | "${remote[@]}" "tar -C $stage -xf -"
"${remote[@]}" "cd $stage && bash install.sh"

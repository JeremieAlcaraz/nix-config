#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
"$ROOT/hosts/daisy/scripts/app-check.sh" twenty >/dev/null
status="$(ssh -o BatchMode=yes -o ConnectTimeout=10 root@daisy "pct status 126 | awk '{print \$2}'")"
[[ "$status" == stopped ]] || { echo "Gardenia policy drift: CT126 is $status, expected stopped" >&2; exit 1; }
printf 'Gardenia check OK: Twenty declaration is valid and CT126 remains intentionally stopped\n'

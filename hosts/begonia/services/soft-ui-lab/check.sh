#!/usr/bin/env bash
set -euo pipefail
[[ $(hostname -s) == begonia ]]
systemctl is-enabled --quiet soft-ui-lab.service soft-ui-lab-sync.timer
systemctl is-active --quiet soft-ui-lab.service soft-ui-lab-sync.timer
[[ $(ss -H -ltn 'sport = :5173' | awk '{print $4}') == 127.0.0.1:5173 ]]
curl -fsS --max-time 5 http://127.0.0.1:5173/ | grep -q 'id="root"'
curl -fsS --max-time 5 http://127.0.0.1:5173/lab/share-sheet/ | grep -q 'id="root"'
curl -fsS --max-time 5 http://127.0.0.1:5173/r/registry.json | python3 -c 'import json,sys; assert json.load(sys.stdin)["items"]'
echo "Soft UI Lab private: service, sync timer, loopback listener, SPA routes and registry OK ($(readlink /srv/soft-ui-lab/current))."

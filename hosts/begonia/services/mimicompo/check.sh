#!/usr/bin/env bash
set -euo pipefail
[[ $(hostname -s) == begonia ]]
systemctl is-enabled --quiet mimicompo.service
systemctl is-active --quiet mimicompo.service
for port in 5173 8090; do
  [[ $(ss -H -ltn "sport = :$port" | awk '{print $4}') == "127.0.0.1:$port" ]]
done
curl -fsS --max-time 5 http://127.0.0.1:8090/api/health >/dev/null
curl -fsS --max-time 5 http://127.0.0.1:5173/ >/dev/null
curl -fsS --max-time 5 'http://127.0.0.1:5173/api/collections/components/records?perPage=1' | python3 -c 'import json,sys; assert isinstance(json.load(sys.stdin)["items"],list)'
curl -fsS --max-time 5 http://127.0.0.1:5173/api/components/index.json | python3 -c 'import json,sys; json.load(sys.stdin)'
echo 'MimiCompo: service, loopback listeners, PocketBase API and reference index OK.'

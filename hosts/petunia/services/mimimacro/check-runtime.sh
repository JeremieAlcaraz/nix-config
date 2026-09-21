#!/usr/bin/env bash
set -euo pipefail

[[ "$(hostname)" == petunia ]]
systemctl is-active --quiet mimimacro.service
systemctl is-enabled --quiet mimimacro.service
[[ "$(stat -c '%U:%G:%a' /etc/mimimacro/api-token)" == root:root:600 ]]
[[ "$(stat -c '%U:%G:%a' /var/lib/mimimacro)" == mimimacro:mimimacro:700 ]]
grep -Fxq 'MM_PUBLIC_URL=https://host.tailnet.example' /etc/mimimacro/runtime.env
grep -Fxq 'MM_MIMIHOME_URL=https://host.tailnet.example' /etc/mimimacro/runtime.env
grep -Fxq 'LoadCredential=api-token:/etc/mimimacro/api-token' /etc/systemd/system/mimimacro.service
[[ -x /opt/mimimacro/ops/state-bundle.py ]]

ss -ltnH '( sport = :7331 )' | grep -Fq '127.0.0.1:7331'
if ss -ltnH '( sport = :7331 )' | awk '{print $4}' | grep -Eq '^(0\.0\.0\.0|\[::\]):7331$'; then
  echo 'MimiMacro unexpectedly listens on a wildcard address' >&2
  exit 1
fi
if ss -ltnH '( sport = :7332 )' | grep -q .; then
  echo 'optional runner must remain inactive' >&2
  exit 1
fi
curl -fsS --max-time 5 http://127.0.0.1:7331/health \
  | python3 -c 'import json,sys; assert json.load(sys.stdin).get("ok") is True'
token=$(cat /etc/mimimacro/api-token)
curl -fsS --max-time 5 -H 'Host: host.tailnet.example' -H "Authorization: Bearer $token" http://127.0.0.1:7331/v1/recipes \
  | python3 -c 'import json,sys; assert sorted(x["id"] for x in json.load(sys.stdin)["recipes"]) == ["bienici-basic", "seloger-basic"]'
curl -fsS --max-time 5 -H 'Host: host.tailnet.example' -H "Authorization: Bearer $token" http://127.0.0.1:7331/v1/capabilities \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["enabledExecutionModes"] == ["current_tab"] and d["enabledRepairModes"] == ["manual"] and "browser_worker" in d["executionModes"] and "ai_proposal" in d["repairModes"]'

printf 'MimiMacro Hub runtime check passed: isolated loopback API, two recipes, current-tab execution and explicit inactive Playwright/AI boundaries.\n'

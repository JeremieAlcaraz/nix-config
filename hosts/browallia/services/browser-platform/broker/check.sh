#!/usr/bin/env bash
set -euo pipefail

TARGET="${BROWALLIA_TARGET:-jeremie@browallia}"
# All expansions in this single-quoted block belong to Browallia.
# shellcheck disable=SC2016
tailscale ssh "$TARGET" 'set -euo pipefail
  systemctl is-enabled --quiet browser-broker.service
  systemctl is-active --quiet browser-broker.service
  test "$(systemctl show -p User --value browser-broker.service)" = browser-broker
  test "$(systemctl show -p MemoryMax --value browser-broker.service)" = 3221225472
  test "$(systemctl show -p TasksMax --value browser-broker.service)" = 512
  test "$(sudo stat -c %a /etc/browser-broker/clients/marigold.env)" = 600
  test "$(sudo stat -c %U:%G /var/lib/browser-broker)" = browser-broker:browser-broker
  test "$(sudo stat -c %a:%U:%G /var/lib/browser-broker/runtime/e2e-clean)" = 700:browser-broker:browser-broker
  test "$(sudo stat -c %a:%U:%G /var/lib/browser-broker/artifacts)" = 750:browser-broker:browser-broker
  ss -ltnH | grep -Eq "127\\.0\\.0\\.1:7333[[:space:]]"
  ! ss -ltnH | grep -Eq "(0\\.0\\.0\\.0|\\[::\\]):7333[[:space:]]"
  curl -fsS http://127.0.0.1:7333/health | python3 -c '\''import json,sys; d=json.load(sys.stdin); assert d["status"] == "ok" and d["version"] == "0.5.0" and d["schemaVersion"] == 5'\''
  broker_pid="$(systemctl show -p MainPID --value browser-broker.service)"
  ps --ppid "$broker_pid" -o args= | grep -Fq "agent-browser-linux-x64 mcp --tools all"
  curl -fsS http://127.0.0.1:7333/dashboard | grep -Fq "Pause automation"
  curl -fsS http://127.0.0.1:7333/dashboard/status | python3 -c '\''import json,sys; d=json.load(sys.stdin); assert d["mode"] in ("automation", "human-control") and isinstance(d["generation"], int)'\''
  test "$(curl -sS -o /dev/null -w "%{http_code}" http://127.0.0.1:7333/v1/)" = 401
  sudo bash -c '\''set -euo pipefail; source /etc/browser-broker/clients/marigold.env; curl -fsS -H "Authorization: Bearer $BROWSER_BROKER_TOKEN" http://127.0.0.1:7333/v1/'\'' | python3 -c '\''import json,sys; d=json.load(sys.stdin); expected={"contract:read","profile:simple-read","profile:recipe-authoring","profile:e2e-clean","profile:operator","human-control:write"}; assert set(d["client"]["scopes"]) == expected and d["features"]["humanControl"] == "active" and d["features"]["commands"] == "active"'\''
  test -z "$(systemctl --failed --no-legend --plain)"'
printf '%s\n' 'Browallia Browser Broker runtime checks passed.'

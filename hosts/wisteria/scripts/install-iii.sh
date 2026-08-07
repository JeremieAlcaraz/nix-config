#!/usr/bin/env bash
# Install iii engine + worker pi on wisteria.
# Called from scripts/apply.sh after provision.sh creates the CT.
set -euo pipefail

echo "==> Installing iii engine"
curl -fsSL https://install.iii.dev/iii/main/install.sh | sh

echo "==> Verifying engine"
iii --version

echo "==> Adding pi worker"
iii worker add pi
iii worker list

echo "==> Wiring pi configuration via configuration::set"
# Defaults : cwd pointing at the workload dir, model left empty (Pi decides)
iii trigger configuration::set --json '{
  "id": "pi",
  "value": {
    "defaults": {
      "agent_dir": "/opt/daisy-apps/iiiobservability/pi-agent",
      "cwd": "/opt/daisy-apps/iiiobservability/work",
      "model": "",
      "thinking_level": "medium",
      "tools": []
    },
    "events_stream": "agent::events",
    "iii_context": true,
    "raw_events_stream": "pi::events"
  }
}'

echo "==> Restarting pi worker to pick up env / agent_dir"
iii worker restart pi
iii worker status pi

echo "==> Smoke test : engine::health::check"
iii trigger engine::health::check --json '{}'

echo "==> Done. Engine listening on ws://0.0.0.0:49134"
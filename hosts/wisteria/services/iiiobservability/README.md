# iiiobservability — service placeholder

Workload declaration for the iii observability stack on wisteria.

## Runtime contract

- Runtime: native-systemd (iii engine + worker process)
- Engine RPC port: 49134
- Engine HTTP / console UI: 3000
- Data paths:
  - `/opt/daisy-apps/iiiobservability/data` — engine state (configurations, rollups, alerts)
  - `/opt/daisy-apps/iiiobservability/traces` — trace export buffer (TBD)
  - `/opt/daisy-apps/iiiobservability/pi-agent` — Pi agent_dir (auth.json, models.yml, etc.) bind-mounted from host

## Service files (TBD — TASK-PIIII-005)

- `iiiobservability.service` — systemd unit for iii engine process
- `iii-worker-pi.service` — systemd unit for the pi worker process

## Secrets

See `secrets/wisteria.yaml.example` at the host root.

## References

- EPIC factory : `~/code/infra/_factory/epic-piiii-observability-iii-pi-tracing/`
- iii worker pi : https://github.com/iii-hq/workers/tree/main/pi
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

## Service files

- `iiiobservability.service` — systemd unit for the iii engine process. The `pi`
  worker is not a separate systemd unit: the engine spawns and supervises it
  as a KVM-backed microVM via `iii worker add pi` (idempotent, run by
  `scripts/install-iii.sh` on every apply).
- `process-compose.yml`, `.env.template`, `check.sh` — required by
  `hosts/daisy/scripts/app-check.sh` even for native-systemd runtimes (see
  `hosts/azalea/services/content/` for the same pattern).

## Secrets

See `secrets/wisteria.yaml.example` at the host root.

## References

- EPIC factory : `~/code/infra/_factory/epic-piiii-observability-iii-pi-tracing/` (local, non versionné ; seuls `ai-resume.txt` et `issues-mapping.json` restent, les specs et plans ont été retirés dans #887)
- iii worker pi : https://github.com/iii-hq/workers/tree/main/pi
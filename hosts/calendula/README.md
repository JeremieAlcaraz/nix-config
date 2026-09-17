# calendula

`calendula` is CT `110` on `crocus` and runs the MimiRemind product under compatibility runtime names inherited from Reminderd.

## Why it exists

It runs the persistent personal reminder daemon. pi, Telegram or scripts can create reminders, but the daemon owns scheduling and delivery so reminders survive closed sessions, restarts or crashes.

This is production-like personal infrastructure: losing the process or its SQLite database can lose scheduled reminders.

## Current state

Observed read-only on 2026-09-12:

- CTID: `110`
- Current hostname: `calendula`
- Target hostname: `calendula`
- LAN IPv4: `192.0.2.10`
- Tailscale IPv4: `192.0.2.20`
- Service: `reminderd.service`
- Listen: `*:8787`
- Stable service URL: `https://host.tailnet.example`
- Direct fallback health: `http://192.0.2.20:8787/health`
- App dir: `/opt/reminderd`
- Env file: `/opt/reminderd/.env` (secret runtime)
- SQLite DB: `/opt/reminderd/reminders.sqlite`

## Declarative files

- `services/mimiremind/systemd/reminderd.service` mirrors the currently observed unit.
- `services/mimiremind/release.json` pins the canonical MimiRemind repository at commit `f0cd3102d6361a0b9ea681b8495045712b0d93be`; the Go `1.26.3` Linux amd64 build is reproducible with SHA-256 `9636d73b7760993205747fb70dcb0d2d300f8cd3ab2618ad4983113641cfbcd9`.
- `scripts/deploy-mimiremind.sh` separates offline planning, staging, coherent safety backup, one-service apply and binary-only rollback.
- `services/mimiremind/mimiremind.env.example` documents expected configuration names without real secrets.
- `services/mimiremind/backup/` declares the encrypted Restic backup, timer and isolated restore smoke contract.
- `scripts/setup-backup.sh` converges backup runtime files only after explicit approval; its default is an offline dry-run.
- `scripts/restore-smoke.sh` restores only into a temporary directory and never replaces production data.
- `scripts/check.sh` performs read-only health checks against the running CT.

## Stable Tailscale service

`svc:mimiremind` is declared in `ops/tailscale/services.json` and terminates private HTTPS on port `443` before proxying to `127.0.0.1:8787`. Its intended network grant names the current Tailscale identities of Marigold (`pi-local`), Jasmine (`mimirelation`) and Aster (`pi-worker`). Update the declared source IP when one of those device identities is replaced.

Infra #769 removed the legacy tailnet-wide allow-all ACL while preserving existing device and service connectivity. The network grant is now effective: Marigold, Jasmine and Aster can reach `svc:mimiremind:443`, while Anemone is denied. Application bearer authentication remains mandatory as an independent layer.

The direct Calendula endpoint remains available as a temporary fallback during consumer migration. Publishing or repairing the VIP must use `just ts-service-add`; never configure it ad hoc or reset Calendula's other Serve mappings. See `runbook.md` for cutover and rollback.

## Provisioning

The CT is tracked as a `pve-ct-provider` LXC under `crocus`.

The repo records the desired service shape and checks. Backup deployment remains an explicit runtime operation and never restarts `reminderd` automatically.

## Secret handling

Never commit `/opt/reminderd/.env`, notification tokens/chat IDs, the `gdrive_crocus` OAuth configuration or the Restic password. Keep only examples and secret field names in Git.

## Backup status

The active repository is `rclone:gdrive_crocus:calendula-reminderd`, with 7 daily snapshots. Snapshot `6e095a07` completed successfully, passed a full Restic data check and was restored into an isolated temporary directory with SQLite integrity `ok`. The daily timer is enabled and active; `inventory.yaml` now truthfully declares `backup.configured: true` under #628.

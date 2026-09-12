# calendula

`calendula` is the target flower name for CT `110`, currently named `reminderd` on `crocus`.

## Why it exists

It runs the persistent personal reminder daemon. pi, Telegram or scripts can create reminders, but the daemon owns scheduling and delivery so reminders survive closed sessions, restarts or crashes.

This is production-like personal infrastructure: losing the process or its SQLite database can lose scheduled reminders.

## Current state

Observed read-only on 2026-05-25:

- CTID: `110`
- Current hostname: `reminderd`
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

- `services/reminderd/systemd/reminderd.service` mirrors the currently observed unit.
- Runtime source is pinned for fleet reconstruction to `reminderd` commit `6d038d2efe470e00ea98b7bc9281b84c62bc5b0b`; the certification build uses Go `1.26.3` with deterministic cross-build flags and verifies SHA-256 `8d3407f49d3f0fa6bc920faffc14b18923a2242ba34bbfb67fd273ca869dbd24`.
- `services/reminderd/reminderd.env.example` documents expected configuration names without real secrets.
- `services/reminderd/backup/` declares the encrypted Restic backup, timer and isolated restore smoke contract.
- `scripts/setup-backup.sh` converges backup runtime files only after explicit approval; its default is an offline dry-run.
- `scripts/restore-smoke.sh` restores only into a temporary directory and never replaces production data.
- `scripts/check.sh` performs read-only health checks against the running CT.

## Stable Tailscale service

`svc:mimiremind` is declared in `ops/tailscale/services.json` and terminates private HTTPS on port `443` before proxying to `127.0.0.1:8787`. Its intended network grant names the current Tailscale identities of Marigold (`pi-local`), Jasmine (`mimirelation`) and Aster (`pi-worker`). Update the declared source IP when one of those device identities is replaced.

The live tailnet still contains a legacy `* -> *:*` ACL which overrides that narrower grant by union. MimiRemind must not be described as network-restricted until a separately reviewed tailnet-wide ACL migration removes that rule; application bearer authentication remains mandatory meanwhile.

The direct Calendula endpoint remains available as a temporary fallback during consumer migration. Publishing or repairing the VIP must use `just ts-service-add`; never configure it ad hoc or reset Calendula's other Serve mappings. See `runbook.md` for cutover and rollback.

## Provisioning

The CT is tracked as a `pve-ct-provider` LXC under `crocus`.

The repo records the desired service shape and checks. Backup deployment remains an explicit runtime operation and never restarts `reminderd` automatically.

## Secret handling

Never commit `/opt/reminderd/.env`, notification tokens/chat IDs, the `gdrive_crocus` OAuth configuration or the Restic password. Keep only examples and secret field names in Git.

## Backup status

The active repository is `rclone:gdrive_crocus:calendula-reminderd`, with 7 daily snapshots. Snapshot `6e095a07` completed successfully, passed a full Restic data check and was restored into an isolated temporary directory with SQLite integrity `ok`. The daily timer is enabled and active; `inventory.yaml` now truthfully declares `backup.configured: true` under #628.

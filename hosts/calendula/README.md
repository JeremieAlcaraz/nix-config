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
- Health: `http://192.0.2.20:8787/health`
- App dir: `/opt/reminderd`
- Env file: `/opt/reminderd/.env` (secret runtime)
- SQLite DB: `/opt/reminderd/reminders.sqlite`

## Declarative files

- `systemd/reminderd.service` mirrors the currently observed unit.
- `reminderd.env.example` documents expected configuration names without real secrets.
- `scripts/check.sh` performs read-only health checks against the running CT.

## Provisioning

The CT is tracked as a `pve-ct-provider` LXC under `crocus`.

The repo records the desired service shape and checks; it does not currently install or restart the service automatically.

## Secret handling

Never commit `/opt/reminderd/.env` or notification tokens/chat IDs. Keep only examples in `reminderd.env.example`.

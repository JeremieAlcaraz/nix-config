# cal-worker on Daisy

## Role

`cal-worker` replaces personal n8n Calendar automations with a small native Go service. It creates or moves a marked `😎 Decompress` block after Google Meet events, removes that block when the source Meet is deleted, and can run the daily attendee reminder job with recipient-level delivery idempotency. It runs in the dedicated flower CT `primrose` on the Proxmox node `daisy`.

## Runtime

- CTID: `131`
- CT hostname / Tailscale node: `primrose`
- Runtime: static Linux `amd64` Go binary under systemd
- Service: `cal-worker.service`
- Binary: `/usr/local/bin/cal-worker`
- State: `/var/lib/cal-worker/cal-worker.sqlite3`
- Secrets: `/etc/cal-worker/cal-worker.env`, root-readable only
- Public port / Tailscale service: none
- OCI runtimes: forbidden and absent

`process-compose.yml` is intentionally empty. systemd is the only process supervisor.

## Deployment

Dry-run by default:

```bash
just daisy-cal-worker-deploy primrose
just daisy-cal-worker-secrets primrose false disabled
```

Apply the binary/service, then establish the safe baseline with the scenario disabled:

```bash
just daisy-cal-worker-secrets primrose false disabled apply
just daisy-cal-worker-deploy primrose apply
```

After baseline and checks, enable the validated scenario:

```bash
just daisy-cal-worker-secrets primrose true disabled apply
```

Enable daily reminders in redacted dry-run without Gmail credentials:

```bash
just daisy-cal-worker-secrets primrose true dry-run apply
```

After dedicated Gmail consent and a controlled-send approval, enable Gmail apply mode:

```bash
just daisy-cal-worker-secrets primrose true apply apply
```

Gmail apply mode was validated on 20 July 2026: the redacted dry-run matched the retained n8n counts, exactly one approved test message was sent, service restart caused no resend, and the controlled Calendar event was removed. Production currently runs with decompression and daily reminders enabled while the source n8n workflows remain disabled.

`disabled`, `dry-run`, and `apply` are deliberately explicit so Calendar polling can remain active while Gmail delivery is stopped or validated.

## Checks and logs

```bash
just daisy-app-check cal-worker primrose
just daisy-app-logs cal-worker primrose cal-worker.service
```

The check verifies systemd state, release checksum, non-root execution, SQLite sync freshness, absence of recent poll failures, and absence of Docker/Podman/nerdctl. Cancellation cleanup is validated with a controlled Calendar lifecycle test before accepting a new release pin.

## Secrets

Calendar OAuth values and the dedicated Gmail refresh token are stored only in the SOPS-encrypted `hosts/daisy/secrets/daisy.yaml`. Gmail uses the minimal `gmail.send` scope and is rendered only in reminder apply mode. `cal-worker-render-secrets.sh` decrypts into a restrictive temporary directory on Marigold, transfers a mode-`0600` environment file, and removes staging files through traps.

## Backup and restore

The durable state is small but preserves sync tokens and execution idempotency. Before Restic, `prepare-backup-source.sh` uses SQLite `.backup` and validates the copy with `PRAGMA quick_check`.

Preferred backup source:

```text
/opt/daisy-apps/cal-worker/backup-source
```

A missing database is recoverable: stop the service, remove the missing/corrupt state, restart with the scenario disabled to establish a non-dispatching baseline, then enable the scenario again. Restoring a known-good SQLite copy avoids that baseline reset.

## Rollback

```bash
ssh root@primrose 'systemctl disable --now cal-worker.service'
```

The deploy helper keeps one previous binary at `/usr/local/bin/cal-worker.previous`. Restore it atomically, start the service, and run the app check. Re-enable the n8n source only if Go must remain disabled; never run both writers simultaneously.

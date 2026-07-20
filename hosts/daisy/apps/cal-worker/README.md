# cal-worker on Daisy

## Role

`cal-worker` replaces the disabled n8n Google Calendar workflow with a small native Go polling service. It creates or moves a marked `😎 Decompress` block after Google Meet events and removes that block when the source Meet is deleted. It runs in the dedicated flower CT `primrose` on the Proxmox node `daisy`.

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
just daisy-cal-worker-secrets primrose false
```

Apply the binary/service, then establish the safe baseline with the scenario disabled:

```bash
just daisy-cal-worker-secrets primrose false apply
just daisy-cal-worker-deploy primrose apply
```

After baseline and checks, enable the validated scenario:

```bash
just daisy-cal-worker-secrets primrose true apply
```

## Checks and logs

```bash
just daisy-app-check cal-worker primrose
just daisy-app-logs cal-worker primrose cal-worker.service
```

The check verifies systemd state, release checksum, non-root execution, SQLite sync freshness, absence of recent poll failures, and absence of Docker/Podman/nerdctl. Cancellation cleanup is validated with a controlled Calendar lifecycle test before accepting a new release pin.

## Secrets

Calendar OAuth values are stored only in the SOPS-encrypted `secrets/daisy/daisy.yaml`. `cal-worker-render-secrets.sh` decrypts into a restrictive temporary directory on Marigold, transfers a mode-`0600` environment file, and removes staging files through traps.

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

# Runbook — calendula

`calendula` is CT `110`, currently named `reminderd`, running the personal reminder daemon.

## Inspect

```bash
ssh crocus 'pct status 110; pct exec 110 -- systemctl is-active reminderd; pct exec 110 -- ss -ltnp | grep 8787'
curl -fsS --max-time 5 http://192.0.2.20:8787/health
```

Or use the repo check:

```bash
hosts/calendula/scripts/check.sh
```

## Runtime paths

- App: `/opt/reminderd`
- Binary: `/opt/reminderd/reminderd`
- Env: `/opt/reminderd/.env` (secret runtime, do not commit)
- SQLite: `/opt/reminderd/reminders.sqlite`
- Systemd unit: `/etc/systemd/system/reminderd.service`

## Runtime source

The daemon source is pinned for reconstruction to the `reminderd` repository at commit `6d038d2efe470e00ea98b7bc9281b84c62bc5b0b`. Build with Go `1.26.3`, `GOOS=linux`, `GOARCH=amd64`, `CGO_ENABLED=0`, `-trimpath`, `-buildvcs=false` and `-ldflags='-s -w'`. The expected binary SHA-256 is `8d3407f49d3f0fa6bc920faffc14b18923a2242ba34bbfb67fd273ca869dbd24`.

Fleet certification validates restored production SQLite offline and starts only a separate synthetic database on port `18787`; restored real reminders are never executed or delivered.

## Restore service unit

This is the currently declared unit:

```bash
scp hosts/calendula/services/reminderd/systemd/reminderd.service crocus:/tmp/reminderd.service
ssh crocus 'pct push 110 /tmp/reminderd.service /etc/systemd/system/reminderd.service && pct exec 110 -- systemctl daemon-reload && pct exec 110 -- systemctl enable reminderd'
```

Do not restart the service automatically unless the maintenance task explicitly calls for it.

## Configure environment

Use `hosts/calendula/services/reminderd/reminderd.env.example` as the shape reference only.

The real file lives at:

```txt
/opt/reminderd/.env
```

It may contain notification tokens or chat IDs. Do not print, copy into logs, or commit it.

## Encrypted backup

The declared backup contract lives in `services/reminderd/backup/` and targets:

```text
rclone:gdrive_crocus:calendula-reminderd
```

The CT has Python's SQLite module even though the `sqlite3` CLI is absent. The preparation script uses the SQLite backup API to create a coherent staging copy without stopping `reminderd`.

Offline plans:

```bash
hosts/calendula/scripts/setup-backup.sh dry-run
hosts/calendula/scripts/restore-smoke.sh dry-run
```

Runtime installation, the first snapshot and the isolated restore each remain separate approval boundaries. See `services/reminderd/backup/README.md` for the exact commands and safety contract.

`backup.configured` is `true` after snapshot `6e095a07`, a full Restic data check, an isolated restore with SQLite integrity `ok`, and activation of the daily timer. Re-run `hosts/calendula/scripts/restore-smoke.sh apply calendula` after material backup changes.

## SQLite production restore

Restore is a maintenance operation:

1. Confirm the backup file is valid and from the expected host.
2. Stop `reminderd`.
3. Replace `/opt/reminderd/reminders.sqlite`.
4. Ensure ownership/permissions match the previous DB file.
5. Start `reminderd`.
6. Run `hosts/calendula/scripts/check.sh`.

Example shape, not to run blindly and never to use for the isolated restore smoke:

```bash
ssh crocus 'pct exec 110 -- systemctl stop reminderd'
ssh crocus 'pct push 110 ./reminders.sqlite.restore /opt/reminderd/reminders.sqlite'
ssh crocus 'pct exec 110 -- systemctl start reminderd'
hosts/calendula/scripts/check.sh
```

## Health expectations

`/health` should return JSON containing:

```json
{"ok":true}
```

The service is considered unhealthy if systemd is inactive, port `8787` is not listening, the SQLite DB is missing, or `/health` does not report `ok: true`.

## Proxmox lifecycle policy

Calendula uses `onboot: true` and `protection: true`. A Crocus reboot may restore the CT before Tailscale or notification endpoints are ready; `reminderd` must tolerate temporary dependency failures without requiring a manual CT start. Changing these flags never implies a service restart. Use the shared lifecycle helper and preserve the emitted rollback evidence.

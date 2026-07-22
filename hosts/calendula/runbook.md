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

## SQLite backup

Read-only backup example:

```bash
ssh crocus 'pct exec 110 -- sqlite3 /opt/reminderd/reminders.sqlite ".backup /opt/reminderd/reminders.sqlite.bak"'
ssh crocus 'pct pull 110 /opt/reminderd/reminders.sqlite.bak ./reminders.sqlite.bak'
```

If `sqlite3` is not installed, either install it in a dedicated maintenance task or stop the service briefly before copying the DB file. Prefer SQLite `.backup` for a live service.

## SQLite restore

Restore is a maintenance operation:

1. Confirm the backup file is valid and from the expected host.
2. Stop `reminderd`.
3. Replace `/opt/reminderd/reminders.sqlite`.
4. Ensure ownership/permissions match the previous DB file.
5. Start `reminderd`.
6. Run `hosts/calendula/scripts/check.sh`.

Example shape, not to run blindly:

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

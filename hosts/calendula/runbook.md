# Runbook — calendula

## Inspect

```bash
ssh crocus 'pct exec 110 -- systemctl is-active reminderd; pct exec 110 -- ss -ltnp | grep 8787'
```

## Runtime paths

- App: `/opt/reminderd`
- Env: `/opt/reminderd/.env` (secret runtime, do not commit)
- SQLite: `/opt/reminderd/reminders.sqlite`

## Next steps

- Version the systemd unit and `.env.example`.
- Add a repeatable health check and backup/restore notes for SQLite.

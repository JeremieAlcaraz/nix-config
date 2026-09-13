# Runbook — calendula

`calendula` is CT `110`, hostname `calendula`, running MimiRemind under preserved Reminderd runtime paths.

## Inspect

```bash
ssh crocus 'pct status 110; pct exec 110 -- systemctl is-active reminderd; pct exec 110 -- ss -ltnp | grep 8787'
curl -fsS --max-time 5 http://192.0.2.20:8787/health
```

Or use the repo check:

```bash
hosts/calendula/scripts/check.sh
```

## Stable Tailscale service

Desired public identity inside the tailnet:

```text
https://host.tailnet.example
```

The declaration in `ops/tailscale/services.json` intends to restrict `svc:mimiremind:443` to the current Tailscale device identities of:

| Consumer | Host | Source selector |
|---|---|---|
| `pi-local` | Marigold | `192.0.2.20` |
| `mimirelation` | Jasmine | `192.0.2.20` |
| `pi-worker` | Aster | `192.0.2.20` |

If a consumer is reprovisioned and receives a new Tailscale identity, update and review this inventory before applying policy. Do not widen the rule to `autogroup:members` or `tag:newmachine` merely to bypass a denied request.

> **Resolved by Infra #769:** the legacy `* -> *:*` ACL was replaced by conservative explicit grants. Marigold, Jasmine and Aster reach `svc:mimiremind:443`; Anemone is denied. Existing device, LAN and other live VIP paths were preserved. The private checksum-guarded rollback artifact remains outside Git.

Pre-checks are read-only:

```bash
just ts-policy-sync
hosts/calendula/scripts/check.sh
```

After reviewing the exact ACL diff and obtaining approval for the ACL, VIP and Serve mutation, publish only through the golden path:

```bash
just ts-service-add mimiremind root@calendula 8787 tag:newmachine http tailscale-ssh
```

Validate the endpoint from Marigold, Jasmine and Aster, and verify denial from at least one device outside the declared source list:

```bash
tailscale ping -c 1 host.tailnet.example
curl -fsS --max-time 12 https://host.tailnet.example/health
ssh root@calendula 'tailscale serve status --json'
```

The current production binary exposes `/health`; validate `/ready` only after the MimiRemind deployment lot adds that endpoint.

### Consumer cutover order

1. Keep `http://host.tailnet.example:8787` configured as the documented fallback.
2. Validate Jasmine before switching the `mimirelation` relay.
3. Switch Pi local on Marigold.
4. Switch only approved Pi workers on Aster.
5. Observe delivery and cancellation before removing any compatibility path in a later lot.

Changing consumer configuration belongs to the dedicated consumer-certification lot; publishing this VIP does not change clients automatically.

### Targeted rollback

The direct Calendula endpoint remains the fallback:

```text
http://host.tailnet.example:8787
```

After reverting clients to that endpoint, preview a targeted service removal:

```bash
just ts-service-drain mimiremind root@calendula dry-run tailscale-ssh
```

Apply the targeted drain only after separate approval. Never use `tailscale serve reset`; other Serve services must remain untouched. Restore with the exact `just ts-service-add` command above.

## Runtime paths

- App: `/opt/reminderd`
- Binary: `/opt/reminderd/reminderd`
- Env: `/opt/reminderd/.env` (secret runtime, do not commit)
- SQLite: `/opt/reminderd/reminders.sqlite`
- Systemd unit: `/etc/systemd/system/reminderd.service`

## Runtime source

The daemon source is pinned in `services/mimiremind/release.json` to the canonical `mimiremind` repository at commit `9312872a6a9fa8636a1731845ca44462f9c1b44e`. Build with Go `1.26.3`, `GOOS=linux`, `GOARCH=amd64`, `CGO_ENABLED=0`, `-trimpath`, `-buildvcs=false` and `-ldflags='-s -w'`. Two clean builds produce SHA-256 `1040acf8fb033eace19e482c5f484910e9097e11d2625e6481a99df67572f753`.

Fleet certification validates restored production SQLite offline and starts only a separate synthetic database on port `18787`; restored real reminders are never executed or delivered.

## Controlled MimiRemind deployment

Runtime naming remains unchanged in this lot. The cosmetic rename is tracked separately in Infra #770.

Offline deterministic plan — no SSH or runtime mutation:

```bash
just calendula-mimiremind-deploy plan
```

Each following step is a separate approval boundary, using the full pinned commit in its confirmation token:

```bash
just calendula-mimiremind-deploy stage stage:9312872a6a9fa8636a1731845ca44462f9c1b44e
just calendula-backup-now calendula
just calendula-mimiremind-deploy backup backup:9312872a6a9fa8636a1731845ca44462f9c1b44e
just calendula-mimiremind-dashboard apply dashboard-user:you@example.com
just calendula-mimiremind-deploy apply apply:9312872a6a9fa8636a1731845ca44462f9c1b44e
```

`stage` copies only the checksum-verified candidate. `backup` preserves the current binary and creates a coherent SQLite safety copy without stopping the service. The dashboard step atomically adds the reviewed Tailscale login allowlist to the private environment without restarting. `apply` stops only `reminderd.service`, atomically swaps the binary, runs additive schema migration, then verifies liveness, readiness, automatic Tailscale dashboard access, metrics authentication, SQLite integrity and row-count stability. Any failed post-swap check automatically restores the previous binary; it does not replace SQLite.

Manual binary rollback:

```bash
just calendula-mimiremind-deploy rollback rollback:9312872a6a9fa8636a1731845ca44462f9c1b44e
```

The database backup under `/opt/reminderd/rollback/<commit>/` is last-resort recovery evidence. Restoring it is a separate destructive maintenance action and is never part of ordinary binary rollback.

## Restore service unit

This is the currently declared unit:

```bash
scp hosts/calendula/services/mimiremind/systemd/reminderd.service crocus:/tmp/reminderd.service
ssh crocus 'pct push 110 /tmp/reminderd.service /etc/systemd/system/reminderd.service && pct exec 110 -- systemctl daemon-reload && pct exec 110 -- systemctl enable reminderd'
```

Do not restart the service automatically unless the maintenance task explicitly calls for it.

## Configure environment

Use `hosts/calendula/services/mimiremind/mimiremind.env.example` as the shape reference only.

The real file lives at:

```txt
/opt/reminderd/.env
```

It may contain notification tokens or chat IDs. Do not print, copy into logs, or commit it.

## Encrypted backup

The declared backup contract lives in `services/mimiremind/backup/` and targets:

```text
rclone:gdrive_crocus:calendula-reminderd
```

The CT has Python's SQLite module even though the `sqlite3` CLI is absent. The preparation script uses the SQLite backup API to create a coherent staging copy without stopping `reminderd`.

Offline plans:

```bash
hosts/calendula/scripts/setup-backup.sh dry-run
hosts/calendula/scripts/restore-smoke.sh dry-run
```

Runtime installation, the first snapshot and the isolated restore each remain separate approval boundaries. See `services/mimiremind/backup/README.md` for the exact commands and safety contract.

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

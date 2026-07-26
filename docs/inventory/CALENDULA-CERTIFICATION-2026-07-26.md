# Calendula reconstruction certification — 2026-07-26

Issue: #627

Result: **PASS**

Calendula is certified with a real isolated SQLite restore and a separate synthetic reminder runtime. Restored production reminders were never started, scheduled or delivered.

## Certified path

1. validated stopped Seedling template CT106 and production Calendula CT110;
2. full-cloned Seedling to disposable CT9110, hostname `calendula-cert`, on Crocus, matching Calendula's declared full-clone placement;
3. started the clone, proved a genuine Tailscale join and recorded the device by stable API ID;
4. cloned reminderd source commit `6d038d2efe470e00ea98b7bc9281b84c62bc5b0b`;
5. built twice-verified deterministic Linux amd64 output with Go `1.26.3`, `CGO_ENABLED=0`, `-trimpath`, `-buildvcs=false`, `-ldflags='-s -w'`, and verified SHA-256 `8d3407f49d3f0fa6bc920faffc14b18923a2242ba34bbfb67fd273ca869dbd24`;
6. read production backup credentials once, staged them only inside CT9110, listed the real repository and restored snapshot `af281c76` into an isolated path;
7. validated the restored database in immutable mode: integrity `ok`, expected `reminders` table, and manifest-matching page count, table count and byte size;
8. never started the restored production database; deployed the verified binary under `/opt/reminderd-cert` with a fresh synthetic DB bound only to `127.0.0.1:18787` and inert notification targets;
9. created a synthetic reminder dated 2099, restarted the service, and proved the reminder remained scheduled in SQLite after restart;
10. proved production CT110's config, status and reminderd service PID/state remained identical;
11. proved Seedling CT106 remained stopped and unchanged;
12. removed synthetic service/database, restored data, credentials and build artifacts, gracefully shut down and destroyed CT9110, deleted only its recorded Tailscale device and independently proved all categories absent.

## Confirmation handling

The user-approved token `certify:calendula:a430ef1180e1c00c` was refused before mutation because `main` advanced to an unrelated Mimosa monitoring commit. No ledger or resource was created. The retry was automatically rebound to the unchanged Calendula adapter at the new HEAD:

```text
certify:calendula:69d047c1da93e423
```

## Successful approved attempt

Commit: `fff45df9a2cca202f7ec752f7a0e6a14a9417a8a`

Confirmation: `certify:calendula:69d047c1da93e423`

Ledger:

```text
~/.local/state/infra/fleet-certification/history/2026-07-26T133904+0000-calendula.json
```

All phases passed:

- `preflight`;
- `build`;
- `clone`;
- `start`;
- `boot`;
- `tailscale_join`;
- `restore_credentials_staged`;
- `restore`;
- `synthetic_runtime`;
- `health`;
- `production_immutable`;
- `source_immutable`;
- `shutdown`.

## Independent cleanup proof

After the successful run:

- the active ledger was absent;
- CTID 9110 was available cluster-wide;
- no `subvol-9110-*` volume existed on Crocus;
- no Tailscale peer named `calendula-cert` existed;
- production CT110 remained running with digest `8dc45a51df0c5f6fa9935b5e9a161e9dbbd38199`;
- Seedling CT106 remained stopped with digest `2650483d1711dde2b7f8810c06ce6b94239ac6d0`;
- restored data, backup credentials, synthetic database/unit and local source/build artifacts were absent;
- the cleanup gate archived the ledger with `status: CLEAN`.

No restored production reminder was executed. No notification was sent. No production restore, production write, Nix command, Notion mutation, Poppy Tailscale mutation or unrelated infrastructure mutation was performed.

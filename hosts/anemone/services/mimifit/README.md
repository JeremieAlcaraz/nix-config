# MimiFit

MimiFit is the private native PocketBase workload assigned to the dedicated `anemone` LXC host.

## Runtime

- PocketBase: `0.39.9`, Linux AMD64 archive pinned by checksum
- Source commit: `3d901d5c4b2daa5ea811e55899f19f7acf9af428`
- Service: `mimifit-pocketbase.service`
- User: dedicated non-login `mimifit` account
- Bind: `127.0.0.1:8090` only
- Releases: `/opt/mimifit/releases/<source>-pb<version>`
- Active release: `/opt/mimifit/current`
- Persistent data: `/var/lib/mimifit/pb_data`
- Migrations: explicit apply with `--automigrate=false`

The Proxmox LXC is the only container boundary. Docker, Podman, containerd and other nested OCI runtimes are forbidden.

## Deployment

```bash
just anemone-apply        # read-only dry-run
just anemone-apply apply  # explicit runtime convergence
just anemone-check        # host and workload verification
```

The apply flow downloads and verifies the official PocketBase archive, extracts the reviewed MimiFit migrations and hooks from the pinned Git commit, stages an immutable release, applies migrations, atomically switches `current`, and enables systemd.

Repeated applies of the same release preserve `pb_data`. A release change with persistent state first requires `mimifit-restic-backup.service` to create and record a fresh encrypted off-host snapshot; deployment stops before candidate installation or migration if that backup fails.

## Recovery contract

PocketBase is installed with the #145 single-user authorization migration, but no real application or recovery account and no personal record is created. A sealed `bootstrap-disabled@example.invalid` superuser with a random discarded password prevents PocketBase from emitting a first-run installer token; it is not usable for login and will be replaced only immediately before the approved personal-data cutover. No Tailscale Serve or `svc:*` publication exists.

`inventory.yaml` declares the encrypted Restic backup as required and configured. Daily snapshots are retained for 7 days and 4 weeks in the dedicated off-CT `gdrive_capsule:anemone-mimifit` repository. Restore rehearsals remain isolated and never replace production data.

See [`backup/README.md`](./backup/README.md) for backup, restore and recovery operations and [`../../runbook.md`](../../runbook.md) for runtime rollback.

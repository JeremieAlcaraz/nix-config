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

Repeated applies of the same release preserve `pb_data`. A release change is refused while persistent state exists and backup/restore remains unconfigured.

## Current safety gate

PocketBase is installed with the #145 single-user authorization migration, but no real application or recovery account and no personal record is created. A sealed `bootstrap-disabled@example.invalid` superuser with a random discarded password prevents PocketBase from emitting a first-run installer token; it is not usable for login and will be replaced only after #147 validates recovery. No Tailscale Serve or `svc:*` publication exists.

`inventory.yaml` declares backup as required and not configured. Issue #147 must implement and rehearse encrypted off-host backup/restore before any real account, personal data or service publication.

See [`backup/README.md`](./backup/README.md) for the active gate and [`../../runbook.md`](../../runbook.md) for operations and rollback.

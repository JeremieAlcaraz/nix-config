# MimiFit

MimiFit is the private native PocketBase workload assigned to the dedicated `anemone` LXC host.

## Runtime

- PocketBase: `0.39.9`, Linux AMD64 archive pinned by checksum
- Source commit: `3d901d5c4b2daa5ea811e55899f19f7acf9af428`
- Service: `mimifit-pocketbase.service`
- User: dedicated non-login `mimifit` account
- Bind: `127.0.0.1:8090` only
- Private endpoint: `https://host.tailnet.example/`
- Tailscale service: `svc:mimifit-pocketbase` on HTTPS 443, proxied to loopback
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

PocketBase settings are encrypted at rest using the 32-character key named by
`--encryptionEnv=MIMIFIT_POCKETBASE_ENCRYPTION_KEY`. The service reads only that
key from `/etc/mimifit/pocketbase-encryption.env`; Garage credentials remain in
the root-only `/root/.config/mimifit/pocketbase-s3.env` and are used only by the
guarded settings convergence script.

Production S3 preparation order for #168:

```bash
just garage-mimifit-pocketbase-prod
just anemone-mimifit-s3-secrets
just anemone-apply
just anemone-mimifit-s3-config
```

The corresponding `apply` modes require the exact confirmation
`MIMIFIT-POCKETBASE-PROD`. The sequence is bucket/key creation, SOPS preparation
and secret transfer, release/schema deployment, then encrypted PocketBase S3
settings convergence. Personal data and media remain outside this workflow.

Repeated applies of the same release preserve `pb_data`. A release change with persistent state first requires `mimifit-restic-backup.service` to create and record a fresh encrypted off-host snapshot; deployment stops before candidate installation or migration if that backup fails.

## Recovery contract

PocketBase is installed with the #145 single-user authorization migration. Before the approved personal-data cutover, a sealed `bootstrap-disabled@example.invalid` superuser prevented PocketBase from emitting installer tokens. Production now contains the approved application and recovery identities; convergence accepts that promoted state while still requiring at least one non-installer superuser and rejecting `__pbinstaller@example.com`. The private Tailscale publication exposes no records without PocketBase authentication.

`inventory.yaml` declares the encrypted Restic backup as required and configured. Daily snapshots are retained for 7 days and 4 weeks in the dedicated off-CT `gdrive_capsule:mimifit` repository. Restore rehearsals remain isolated and never replace production data. PocketBase
metadata recovery and Garage object recovery are certified independently because
PocketBase backup ZIPs exclude files stored in S3.

## Private Tailscale publication

The Android production transport reaches PocketBase only through the declared
`svc:mimifit-pocketbase` Tailscale Service. Tailscale terminates HTTPS 443 and
proxies to `http://127.0.0.1:8090`; PocketBase never binds a LAN, Tailnet or
public interface. The service is declared in `ops/tailscale/services.json` and
must be converged only through `just ts-service-add`.

Verification:

```bash
just ts-policy-sync
just anemone-check
tailscale ping -c 1 host.tailnet.example
curl -fsS https://host.tailnet.example/api/health
```

Targeted rollback drains the service and removes only its HTTPS endpoint; it
must never use `tailscale serve reset` because that could remove unrelated
services. PocketBase and `/var/lib/mimifit/pb_data` remain running and unchanged.

See [`backup/README.md`](./backup/README.md) for backup, restore and recovery operations and [`../../runbook.md`](../../runbook.md) for runtime rollback.

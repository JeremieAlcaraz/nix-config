# Garage on Daisy

Garage is the S3-compatible object store restored from former `poppy` and hosted in a dedicated lightweight LXC CT on `daisy`.

## Runtime

- Proxmox node: `daisy`
- CTID: `120`
- CT hostname: `garage`
- LAN IP observed: `192.0.2.10`
- Runtime: rootful Podman inside the CT, because Garage was already declared as a containerized service on `poppy`
- Image: `docker.io/dxflrs/garage:v2.2.0`
- Persistent path: `/opt/daisy-apps/garage/data`
- Config path: `/opt/daisy-apps/garage/garage-prod.toml`

## Ports inside CT

| Port | Purpose |
| ---: | --- |
| 3900 | S3 API |
| 3901 | Garage RPC |
| 3902 | S3 web endpoint |
| 3903 | Admin API |
| 3904 | K2V API |

## Restore source

- Restic repo: `rclone:gdrive_capsule:garage`
- Latest restored snapshot during migration: `e8af85ac` from 2026-07-06
- Source path in backup: `/root/apps/garage/data`

## Commands

Bootstrap packages/service files on the CT:

```bash
just daisy-garage-bootstrap
```

Render and push secrets/config from SOPS:

```bash
just daisy-garage-render-secrets
```

Restore from restic, dry-run by default:

```bash
just daisy-garage-restore
just daisy-garage-restore apply
```

Check live service:

```bash
just daisy-garage-check
```

## Current status

Garage is restored and running inside CT `120` on `daisy`.

Validated:

- `garage.service` active in CT;
- S3 API on `127.0.0.1:3900` returns HTTP 403 for unauthenticated root request, which proves reachability;
- Admin API on `127.0.0.1:3903` returns HTTP 400 for unauthenticated root request;
- bucket list contains expected buckets including `memos`, `twenty`, `mimifit-media`, `inspiration`, `imagia`, `brand`, and `j12z-assets`.

## Tailscale cutover

No Tailscale service cutover is applied by this app declaration.

Current `svc:s3` and `svc:garage` still point to dead `poppy`. Before cutover, choose the exposure model:

1. install/join Tailscale inside the `garage` CT and use `just daisy-service-add s3 garage 3900 apply`; or
2. add an explicit localhost proxy on `daisy` from `127.0.0.1:3900` to the CT IP, then publish from `daisy`.

Do not cut over before an external smoke test is ready.

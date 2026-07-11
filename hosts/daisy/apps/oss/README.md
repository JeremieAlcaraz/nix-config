# OSS Observatory on Daisy

OSS Observatory UI is restored from former `poppy` onto a dedicated lightweight LXC CT on `daisy`.

## Runtime

- Proxmox node: `daisy`
- CTID: `127`
- CT hostname: `cosmos`
- LAN IP observed: `192.0.2.10`
- Tailscale IP observed: `192.0.2.20`
- Tailscale DNS observed: `host.tailnet.example`
- Public service: `svc:oss` / `https://host.tailnet.example/`
- Runtime: rootful Podman inside the CT
- Local app port: `3010` -> container `8090`
- Image: `host.tailnet.example/jeremiealcaraz/oss-observatory:main-42acab472ff2@sha256:ccd2ece2e7767aae2908f58e7f0051fd409bcf5d65ee708f98f91618734fd890`

The CT uses the flower hostname `cosmos`; the application name remains only the Tailscale service name `svc:oss`.

## Important safety note

The former `oss-ops` sidecar is **not** launched. Replaying the old compose triggered a `crun` D-state / RCU stall on `daisy` and required a physical power cycle.

Follow-up #496 tracks rebuilding `svc:oss-ops` safely without bind-mounting the Tailscale socket or `/root/.ssh` wholesale into Podman.

## Data

- Persistent path in CT: `/opt/daisy-apps/oss/data`
- Container mount: `/data`
- Restic repo: `rclone:gdrive_capsule:oss`
- Restored snapshot: `b5518d8c`
- Restored snapshot date: `2026-07-06T09:55:00Z`
- Former source path: `/root/apps/oss/data`

Secrets live only on the CT in `/opt/daisy-apps/oss/.env` and are not committed.

## Backups

- Service: `oss-restic-backup.service`
- Timer: `oss-restic-backup.timer`
- Schedule: daily around `03:40 UTC` with `RandomizedDelaySec=5m`
- Source: `/opt/daisy-apps/oss/data`
- Repo: `rclone:gdrive_capsule:oss`
- Snapshot host: `cosmos`
- Tags: `oss`, `daisy`
- Verified snapshot: `91d98b7e`

Status check:

```bash
just daisy-app-restic-status oss cosmos
```

## Checks

From the repo:

```bash
just daisy-app-check oss cosmos
```

Inside or via SSH to the CT:

```bash
systemctl is-active oss.service
podman ps
curl -s -o /dev/null -w 'health=%{http_code}\n' http://127.0.0.1:3010/api/health
curl -s -o /dev/null -w 'local=%{http_code}\n' http://127.0.0.1:3010/
tailscale status --self
```

External smoke test:

```bash
curl -s -o /dev/null -w 'http=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
```

Expected result: HTTP `200`, TLS `verify=0`.

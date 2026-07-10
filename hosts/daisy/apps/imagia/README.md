# Imagia on Daisy

Imagia is a visual prompt/image library app restored from former `poppy` onto a dedicated lightweight LXC CT on `daisy`.

## Runtime

- Proxmox node: `daisy`
- CTID: `123`
- CT hostname: `dahlia`
- LAN IP observed: `192.0.2.10`
- Tailscale IP observed: `192.0.2.20`
- Tailscale DNS observed: `host.tailnet.example`
- Public service: `svc:imagia` / `https://host.tailnet.example/`
- Runtime: rootful Podman inside the CT, matching the former containerized `poppy` deployment
- Image: `host.tailnet.example/jeremiealcaraz/imagia:v0.1.9@sha256:553884e29cd9d41f927566a38dc0f5ce59e3d0c96963c4fb2cdff40e9b76750b`
- Local app port: `3006`

The CT uses the flower hostname `dahlia`; the application name remains only the Tailscale service name `svc:imagia`.

## Data

- Persistent path in CT: `/opt/daisy-apps/imagia/.local`
- Container mount: `/app/.local`
- Restic repo: `rclone:gdrive_capsule:imagia`
- Restored snapshot: `9bfb269d`
- Restored snapshot date: `2026-07-05T01:09:34Z`
- Former source path: `/root/apps/imagia/.local`
- Garage bucket: `imagia`
- Garage endpoint: `https://host.tailnet.example`

Secrets live only on the CT in `/opt/daisy-apps/imagia/.env` and are not committed.

## Backups

Imagia is backed up automatically from the `dahlia` CT using a Daisy-managed restic timer:

- Service: `imagia-restic-backup.service`
- Timer: `imagia-restic-backup.timer`
- Schedule: daily around `03:05 UTC` with `RandomizedDelaySec=5m`
- Source: `/opt/daisy-apps/imagia/.local`
- Repo: `rclone:gdrive_capsule:imagia`
- Snapshot host: `dahlia`
- Tags: `imagia`, `daisy`
- Retention: `--keep-daily 7 --prune`

Status check:

```bash
just daisy-app-restic-status imagia dahlia
```

Manual run:

```bash
ssh root@dahlia 'systemctl start imagia-restic-backup.service'
```

## Tailscale cutover

Applied on 2026-07-10:

- canonical service: `svc:imagia -> root@dahlia:3006`;
- public URL: `https://host.tailnet.example/`;
- former `poppy:3008` target replaced in `ops/tailscale/services.json`.

## Checks

From the repo:

```bash
just daisy-app-check imagia dahlia
```

Inside or via SSH to the CT:

```bash
systemctl is-active imagia.service
curl -s -o /dev/null -w 'health=%{http_code}\n' http://127.0.0.1:3006/api/health
curl -s -o /dev/null -w 'local=%{http_code}\n' http://127.0.0.1:3006/
tailscale status --self
```

External smoke test:

```bash
curl -s -o /dev/null -w 'http=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
```

Expected result: `http=200 verify=0`.

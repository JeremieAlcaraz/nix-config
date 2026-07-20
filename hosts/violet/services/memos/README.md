# Memos on Daisy

Memos is the first user-facing app restored from former `poppy` onto a dedicated lightweight LXC CT on `daisy`.

## Runtime

- Proxmox node: `daisy`
- CTID: `121`
- CT hostname: `violet`
- LAN IP observed: `192.0.2.10`
- Tailscale IP observed: `192.0.2.20`
- Tailscale DNS observed: `host.tailnet.example`
- Public service: `svc:memos` / `https://host.tailnet.example/`
- Runtime: rootful Podman inside the CT, matching the former containerized `poppy` deployment
- Image: `host.tailnet.example/jeremiealcaraz/memos:v0.29.1-jja.6@sha256:5e6ecf4f5ed940e29e5ad874c9b22cde86974c0af22a8b9e9233e05421c22ff2`
- Local app port: `5230`

The CT hostname is intentionally the flower name `violet`, not the app name `memos`, because machines and CTs follow the infra flower-name convention while `svc:memos` owns the public app DNS name `host.tailnet.example`.

## Data

- Persistent path in CT: `/opt/daisy-apps/memos/data`
- Container mount: `/var/opt/memos`
- Restic repo: `rclone:gdrive_capsule:memos`
- Restored snapshot: `e4566f3f`
- Restored snapshot date: `2026-07-05T00:04:17Z`
- Former source path: `/root/apps/memos/data`

Restore procedure used:

```bash
export RESTIC_PASSWORD_FILE=/root/.config/restic/password
restic restore latest --repo rclone:gdrive_capsule:memos --target /tmp/memos-restore
src=$(find /tmp/memos-restore -type d -path '*/root/apps/memos/data' | head -n1)
mkdir -p /opt/daisy-apps/memos/data
find /opt/daisy-apps/memos/data -mindepth 1 -delete
cp -a "$src/." /opt/daisy-apps/memos/data/
```

## Backups

Memos is backed up automatically from the `violet` CT using a Daisy-managed restic timer:

- Service: `memos-restic-backup.service`
- Timer: `memos-restic-backup.timer`
- Schedule: daily around `02:00 UTC` with `RandomizedDelaySec=5m`
- Source: `/opt/daisy-apps/memos/data`
- Repo: `rclone:gdrive_capsule:memos`
- Snapshot host: `violet`
- Tags: `memos`, `daisy`
- Retention: `--keep-daily 7 --prune`

Status check:

```bash
just daisy-app-restic-status memos violet
```

Manual run:

```bash
ssh root@violet 'systemctl start memos-restic-backup.service'
```

## Tailscale cutover

Applied on 2026-07-09:

- canonical service: `svc:memos -> root@violet:5230`;
- public URL: `https://host.tailnet.example/`;
- former `poppy:5230` target replaced in `ops/tailscale/services.json`.

## Checks

From the repo:

```bash
just daisy-app-check memos violet
```

Inside or via SSH to the CT:

```bash
systemctl is-active memos.service
curl -s -o /dev/null -w 'local=%{http_code}\n' http://127.0.0.1:5230/
tailscale status --self
```

External smoke test:

```bash
curl -s -o /dev/null -w 'http=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
```

Expected result: `http=200 verify=0`.

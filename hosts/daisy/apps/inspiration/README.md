# Inspiration on Daisy

Inspiration is a visual inspiration/moodboard app restored from former `poppy` onto a dedicated lightweight LXC CT on `daisy`.

## Runtime

- Proxmox node: `daisy`
- CTID: `122`
- CT hostname: `zinnia`
- LAN IP observed: `192.0.2.10`
- Tailscale IP observed: `192.0.2.20`
- Tailscale DNS observed: `host.tailnet.example`
- Public service: `svc:inspiration` / `https://host.tailnet.example/`
- Runtime: native Node.js systemd service
- Source: `inspiration` commit `2e754230ee897ce9c8f65b086f3a40ff47a1df18`
- Runtime path: `/opt/daisy-apps/inspiration/app`
- Local app port: `3005`

The CT uses the flower hostname `zinnia`; the application name remains only the Tailscale service name `svc:inspiration`. #507 migrated this app from Podman to native Node.js and purged Podman/Buildah/crun from the CT.

## Data

- Persistent path in CT: `/opt/daisy-apps/inspiration`
- Native runtime symlinks:
  - `/opt/daisy-apps/inspiration/app/assets -> ../assets`
  - `/opt/daisy-apps/inspiration/app/.local -> ../.local`
- Restic repo: `rclone:gdrive_capsule:inspiration`
- Restored snapshot: `e99e4ced`
- Restored snapshot date: `2026-07-05T00:52:51Z`
- Former source path: `/root/apps/inspiration`
- Garage bucket: `inspiration`
- Garage endpoint: `https://host.tailnet.example`

Secrets live only on the CT in `/opt/daisy-apps/inspiration/.env` and are not committed.

## Backups

Inspiration is backed up automatically from the `zinnia` CT using a Daisy-managed restic timer:

- Service: `inspiration-restic-backup.service`
- Timer: `inspiration-restic-backup.timer`
- Schedule: daily around `02:50 UTC` with `RandomizedDelaySec=5m`
- Source: `/opt/daisy-apps/inspiration`
- Repo: `rclone:gdrive_capsule:inspiration`
- Snapshot host: `zinnia`
- Tags: `inspiration`, `daisy`
- Retention: `--keep-daily 7 --prune`

The backup excludes `.env`, `.env.*`, `*.env`, `*.env.*`, and `restic-backup.env` so CT-local secrets are not written to the restic repository.

Status check:

```bash
just daisy-app-restic-status inspiration zinnia
```

Manual run:

```bash
ssh root@zinnia 'systemctl start inspiration-restic-backup.service'
```

## Tailscale cutover

Applied on 2026-07-09:

- canonical service: `svc:inspiration -> root@zinnia:3005`;
- public URL: `https://host.tailnet.example/`;
- former `poppy:3007` target replaced in `ops/tailscale/services.json`.

## Checks

From the repo:

```bash
just daisy-native-node-deploy inspiration zinnia       # dry-run redeploy plan
just daisy-native-node-deploy inspiration zinnia apply # rebuild/redeploy from release.conf
just daisy-app-check inspiration zinnia
```

Inside or via SSH to the CT:

```bash
systemctl is-active inspiration.service
curl -s -o /dev/null -w 'local=%{http_code}\n' http://127.0.0.1:3005/
tailscale status --self
```

External smoke test:

```bash
curl -s -o /dev/null -w 'http=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
```

Expected result: `http=200 verify=0`.

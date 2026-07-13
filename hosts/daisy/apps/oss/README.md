# OSS Observatory on Daisy

OSS Observatory UI is restored from former `poppy` onto a dedicated lightweight LXC CT on `daisy`.

## Runtime

- Proxmox node: `daisy`
- CTID: `127`
- CT hostname: `cosmos`
- LAN IP observed: `192.0.2.10`
- Tailscale IP observed: `192.0.2.20`
- Tailscale DNS observed: `host.tailnet.example`
- Public UI service: `svc:oss` / `https://host.tailnet.example/`
- Public ops service: `svc:oss-ops` / `https://host.tailnet.example/`
- UI runtime: rootful Podman inside the CT
- Ops runtime: native Node.js systemd service inside the CT, using CT-local Tailscale SSH
- Local UI port: `3010` -> container `8090`
- Local ops port: `8788`
- Image/source: `host.tailnet.example/jeremiealcaraz/oss-observatory:main-42acab472ff2@sha256:ccd2ece2e7767aae2908f58e7f0051fd409bcf5d65ee708f98f91618734fd890`

The CT uses the flower hostname `cosmos`; the application name remains only the Tailscale service name `svc:oss`.

## Native feasibility decision

#510 evaluated the mixed Cosmos runtime and kept the current service state unchanged. The OSS UI is a good native migration candidate because the app already has a production Node/PocketBase runtime (`scripts/start-production.mjs` in the source repo), while the ops bridge is already native and should be preserved.

The migration is split to #527 because it must keep the safe native `oss-ops.service` path and must not reintroduce the former Podman sidecar that bind-mounted Tailscale/SSH into a container.

## Important safety note

The former `oss-ops` Podman sidecar is **not** launched. Replaying the old compose triggered a `crun` D-state / RCU stall on `daisy` and required a physical power cycle.

`svc:oss-ops` is restored in a safer mode:

- native Node.js service in the `cosmos` CT;
- no Tailscale socket bind-mounted into Podman;
- no `/root/.ssh` bind-mounted into Podman;
- uses the CT's own Tailscale SSH session to reach `crocus`/`aster`;
- uses a minimal CT-local infra checkout under `/opt/daisy-apps/oss/ops/infra` for `hosts/aster/scripts/pi-task-run.sh`.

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
curl -s -o /dev/null -w 'ops=%{http_code}\n' http://127.0.0.1:8788/health
curl -s http://127.0.0.1:8788/aster/status | jq '.ok, .status'
tailscale status --self
```

External smoke test:

```bash
curl -s -o /dev/null -w 'http=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
curl -s -o /dev/null -w 'ops=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/health
curl -s https://host.tailnet.example/aster/status | jq '.ok, .status'
```

Expected result: HTTP `200`, TLS `verify=0`; `/aster/status` returns `ok: true`.

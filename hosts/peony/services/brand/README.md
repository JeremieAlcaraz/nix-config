# Brand on Daisy

Brand is restored from former `poppy` onto a dedicated lightweight LXC CT on `daisy`.

## Runtime

- Proxmox node: `daisy`
- CTID: `124`
- CT hostname: `peony`
- LAN IP observed: `192.0.2.10`
- Tailscale IP observed: `192.0.2.20`
- Tailscale DNS observed: `host.tailnet.example`
- Tailnet service: `svc:brand` / `https://host.tailnet.example/`
- Runtime: native Node.js app plus native PocketBase binary
- Source: `brand` commit `10aec5b9e447f9665d3de0a2cb77126a62a6d8ce`
- Runtime path: `/opt/daisy-apps/brand/app`
- Rollback image reference: `host.tailnet.example/jeremiealcaraz/brand:v0.1.1@sha256:b6f7c98ac0d864a45f0912aee545abbaae0942accff522248d3032dbe7d97740`
- PocketBase binary: `0.38.1` at `/opt/daisy-apps/brand/app/.bin/pocketbase`
- PocketBase archive verification: `scripts/install-pocketbase.mjs` verifies the pinned upstream release checksum before unzip
- Local app port: `3006`
- Local PocketBase port: `8090`

The CT uses the flower hostname `peony`; the application name remains only the Tailscale service name `svc:brand`.

## Data

- Persistent path in CT: `/opt/daisy-apps/brand`
- App persistent link: `/opt/daisy-apps/brand/app/.local -> ../.local`
- PocketBase data paths:
  - `/opt/daisy-apps/brand/pocketbase/pb_data -> /pb/pb_data`
  - `/opt/daisy-apps/brand/pocketbase/pb_migrations -> /pb/pb_migrations`
  - `/opt/daisy-apps/brand/pocketbase/pb_hooks -> /pb/pb_hooks`
- Restic repo: `rclone:gdrive_capsule:brand`
- Restored snapshot: `aa12edfe`
- Restored snapshot date: `2026-07-06T09:53:57Z`
- Former source path: `/root/apps/brand`
- Garage bucket: `brand`
- Authenticated Garage S3 API: `https://host.tailnet.example`
- Credentialless tailnet website reads: `https://host.tailnet.example/<object-key>`

Brand currently has no canonical Internet-public object origin. The application proxies object reads through `/api/storage/*` and creates signed links against the authenticated tailnet S3 API. Endpoint roles are defined in `docs/reference/garage-endpoint-policy.md`.

Secrets live only on the CT in `/opt/daisy-apps/brand/.env` and are not committed.

## Isolated live-like development

Brand engineers run `just dev-live` locally against a dedicated development bucket/key, never against production `brand` credentials:

- Development Garage bucket: `brand-dev`
- Development Garage key: `brand-dev-app` (read/write on `brand-dev` only, denied on `brand`)
- Provisioned declaratively from `hosts/lotus/services/garage/ensure-brand-dev.sh` (see `hosts/lotus/services/garage/README.md`)
- Production data is consumed read-only through `https://host.tailnet.example/pb/api/collections/...` and `https://host.tailnet.example/api/storage/*`; a separate, isolated PocketBase instance under the Brand repository's `.local/dev-live/pb_data` receives the imported snapshot
- Production Garage/PocketBase state is never mutated by this workflow

## Backups

Brand is backed up automatically from the `peony` CT using a Daisy-managed restic timer:

- Service: `brand-restic-backup.service`
- Timer: `brand-restic-backup.timer`
- Schedule: daily around `03:15 UTC` with `RandomizedDelaySec=5m`
- Source: `/opt/daisy-apps/brand`
- Repo: `rclone:gdrive_capsule:brand`
- Snapshot host: `peony`
- Tags: `brand`, `daisy`
- Retention: `--keep-daily 7 --prune`

The backup excludes `.env`, `.env.*`, `*.env`, `*.env.*`, and `restic-backup.env` so CT-local secrets are not written to the restic repository.

Status check:

```bash
just daisy-app-restic-status brand peony
```

Manual run:

```bash
ssh root@peony 'systemctl start brand-restic-backup.service'
```

## Tailscale cutover

Applied on 2026-07-10:

- canonical service: `svc:brand -> root@peony:3006`;
- tailnet URL: `https://host.tailnet.example/`;
- former `poppy:3009` target replaced in `ops/tailscale/services.json`.

## Checks

From the repo:

```bash
just daisy-app-check brand peony
```

Inside or via SSH to the CT:

```bash
systemctl is-active brand-pocketbase.service brand.service
systemctl cat brand-pocketbase.service brand.service | grep ExecStart
curl -s -o /dev/null -w 'pb=%{http_code}\n' http://127.0.0.1:8090/api/health
curl -s -o /dev/null -w 'health=%{http_code}\n' http://127.0.0.1:3006/api/health
curl -s -o /dev/null -w 'local=%{http_code}\n' http://127.0.0.1:3006/
tailscale status --self
```

External smoke test:

```bash
curl -s -o /dev/null -w 'http=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
```

Expected result: `http=200 verify=0`.

`check.sh` also makes read-only requests for the Brand `items` and `tags` collections through `http://127.0.0.1:3006/pb/...`; it validates the PocketBase list-response shape without requiring any fixed seed count.

Podman/Buildah/crun were purged from `peony` after the native migration; steady-state Brand runtime no longer depends on a container runtime inside the CT.

# Content on Daisy

J12Z Content is restored from former `poppy` onto a dedicated lightweight LXC CT on `daisy`.

## Runtime

- Proxmox node: `daisy`
- CTID: `128`
- CT hostname: `azalea`
- LAN IP observed: `192.0.2.10`
- Tailscale IP observed: `192.0.2.20`
- Tailscale DNS observed: `host.tailnet.example`
- Public service: `svc:content` / `https://host.tailnet.example/`
- Runtime: rootful Podman inside the CT, with local `socat` proxy
- Local app port: `3011` -> container `3334`
- Image: `host.tailnet.example/jeremiealcaraz/kiwifs:v0.20.1-content-runtime.10@sha256:6852f966734820d0ebebc24e0f278e78ad21e32c16db4c77b900ea9151520ffb`

The CT uses the flower hostname `azalea`; the application name remains only the Tailscale service name `svc:content`.

## Native feasibility decision

#510 evaluated Content/KiwiFS and kept the current service state unchanged. Native migration looks feasible because KiwiFS is a Go app with native build/release configuration, but it should be a dedicated task: the current container also includes runtime tools such as `git`, `pandoc`, `node/npm`, `python3/pip`, `chromium`, `marp-cli`, and `mkdocs`, and the existing publish flow/state directories must be preserved.

The migration is split to #528.

## Data model

- Canonical content source: `https://host.tailnet.example/jeremiealcaraz/j12z-content.git`
- Checkout in CT: `/opt/daisy-apps/content/knowledge`
- Published filtered tree: `/opt/daisy-apps/content/serve-root`
- KiwiFS writable state: `/opt/daisy-apps/content/kiwi-state`
- Derived/rebuildable state: `/opt/daisy-apps/content/surreal`
- Published head verified: `d3ad6f2c71ba`

`content-publish.service` pulls `j12z-content`, runs `just validate`, and rebuilds `serve-root` from the repo `.kiwiignore` policy. `content-publish.timer` refreshes every 10 minutes.

## Backups

- Service: `content-restic-backup.service`
- Timer: `content-restic-backup.timer`
- Schedule: daily around `03:50 UTC` with `RandomizedDelaySec=5m`
- Repo: `rclone:gdrive_capsule:content`
- Snapshot host: `azalea`
- Tags: `content`, `daisy`
- Source: `/opt/daisy-apps/content/backup-source`
- Pre-backup: `/opt/daisy-apps/content/prepare-backup-source.sh`
- Verified snapshot: `d1c6f8e9`

The backup source intentionally contains the published tree, KiwiFS state, derived state, and metadata. The canonical Markdown checkout remains Git-backed and is not the primary backup source.

## Checks

From the repo:

```bash
just daisy-app-check content azalea
just daisy-app-restic-status content azalea
```

Inside or via SSH to the CT:

```bash
systemctl is-active content.service content-proxy.service content-publish.timer
podman ps
curl -s -o /dev/null -w 'tree=%{http_code}\n' http://127.0.0.1:3011/api/kiwi/tree
/opt/daisy-apps/content/scripts/content-publish-status.sh
```

External smoke test:

```bash
curl -s -o /dev/null -w 'root=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
curl -s -o /dev/null -w 'tree=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/api/kiwi/tree
```

Expected result: HTTP `200`, TLS `verify=0`.

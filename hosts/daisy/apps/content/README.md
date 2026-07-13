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
- Runtime: native KiwiFS binary managed by systemd
- Local app port: `3011`
- KiwiFS source: `kiwifs@61df7c0de9040a5881dbf3d45d779996bd5d7c91` / `v0.20.1-content-runtime.10`
- Native binary SHA-256 (`linux/amd64`): `7fa5cec48d4dc515c26261fcbf260007ff1b58fc2a64cbbbb3d84a69f491369d`
- Rollback image: `host.tailnet.example/jeremiealcaraz/kiwifs:v0.20.1-content-runtime.10@sha256:6852f966734820d0ebebc24e0f278e78ad21e32c16db4c77b900ea9151520ffb`

The CT uses the flower hostname `azalea`; the application name remains only the Tailscale service name `svc:content`.

Redeploy the pinned native binary and app declaration from infra with:

```bash
just daisy-content-native-deploy azalea
just daisy-content-native-deploy azalea apply
```

## Native feasibility decision

#510 evaluated Content/KiwiFS and split native migration to #528 because the container included runtime tools and the publish flow/state directories needed careful preservation.

#528 migrated Content/KiwiFS to a native `linux/amd64` KiwiFS binary built from the pinned source ref above. The CT keeps explicit runtime tools (`git`, `pandoc`, `node/npm`, `python3/pip`, `chromium`, `marp-cli`, and `mkdocs`) for parity with the former content runtime image.

## Data model

- Canonical content source: `https://host.tailnet.example/jeremiealcaraz/j12z-content.git`
- Checkout in CT: `/opt/daisy-apps/content/knowledge`
- Published filtered tree: `/opt/daisy-apps/content/serve-root`
- KiwiFS writable state: `/opt/daisy-apps/content/kiwi-state`
- Derived/rebuildable state: `/opt/daisy-apps/content/surreal`
- Published head verified after native migration: `35fbde0b9702`

`content-publish.service` pulls `j12z-content`, runs `just validate`, and rebuilds `serve-root` from the repo `.kiwiignore` policy. `content-publish.timer` refreshes every 10 minutes. #528 removed the old fixed editorial-directory gate from the publish script so the filtered serve root can follow the current source repo layout while still preventing technical path leakage.

## Backups

- Service: `content-restic-backup.service`
- Timer: `content-restic-backup.timer`
- Schedule: daily around `03:50 UTC` with `RandomizedDelaySec=5m`
- Repo: `rclone:gdrive_capsule:content`
- Snapshot host: `azalea`
- Tags: `content`, `daisy`
- Source: `/opt/daisy-apps/content/backup-source`
- Pre-backup: `/opt/daisy-apps/content/prepare-backup-source.sh`
- Verified snapshots: `fa3091d3` before native migration, `286bad88` after native migration

The backup source intentionally contains the published tree, KiwiFS state, derived state, and metadata. The canonical Markdown checkout remains Git-backed and is not the primary backup source.

## Checks

From the repo:

```bash
just daisy-app-check content azalea
just daisy-app-restic-status content azalea
```

Inside or via SSH to the CT:

```bash
systemctl is-active content.service content-publish.timer
/opt/daisy-apps/content/bin/kiwifs --version
curl -s -o /dev/null -w 'tree=%{http_code}\n' http://127.0.0.1:3011/api/kiwi/tree
/opt/daisy-apps/content/scripts/content-publish-status.sh
```

External smoke test:

```bash
curl -s -o /dev/null -w 'root=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
curl -s -o /dev/null -w 'tree=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/api/kiwi/tree
```

Expected result: HTTP `200`, TLS `verify=0`.

Podman/Buildah/crun were purged from `azalea` after the native migration validated. The old `content-proxy.service` is retained only as a compatibility placeholder because KiwiFS now binds `127.0.0.1:3011` directly.

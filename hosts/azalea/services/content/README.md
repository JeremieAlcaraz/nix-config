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
- KiwiFS source: `j12zcontent@ce7530ac3c7654550e00f8024b196bc0ade18908` / `j12zcontent-ce7530a`
- Native binary SHA-256 (`linux/amd64`): `b936f8acc33e15bf3d57a1ae29599e2a7279ddbfa6202e30ae4351ca784decc2`
- Legacy emergency rollback image from the former container runtime only: `host.tailnet.example/jeremiealcaraz/kiwifs:v0.20.1-content-runtime.10@sha256:6852f966734820d0ebebc24e0f278e78ad21e32c16db4c77b900ea9151520ffb`

The CT uses the flower hostname `azalea`; the application name remains only the Tailscale service name `svc:content`.

Redeploy the pinned native binary and app declaration from infra with:

```bash
just daisy-content-native-deploy azalea
just daisy-content-native-deploy azalea apply
```

## Native feasibility decision

#510 evaluated Content/KiwiFS and split native migration to #528 because the container included runtime tools and the publish flow/state directories needed careful preservation.

#528 migrated Content/KiwiFS to a native `linux/amd64` KiwiFS binary. #531 repointed the reproducible native build to the active `j12zcontent` source and #533 build contract (`just kiwi-build-native`) instead of the archived standalone KiwiFS repo. #536 added a Tailscale DNS preflight for publish/status flows so stale MagicDNS is repaired by one local `tailscaled` restart only. The CT keeps explicit runtime tools (`git`, `pandoc`, `node/npm`, `python3/pip`, `chromium`, `marp-cli`, and `mkdocs`) for parity with the former content runtime image.

## Data model

- Canonical content source: `https://host.tailnet.example/jeremiealcaraz/j12zcontent.git`
- Checkout in CT: `/opt/daisy-apps/content/knowledge`
- Published filtered tree: `/opt/daisy-apps/content/serve-root`
- KiwiFS writable state: `/opt/daisy-apps/content/kiwi-state`
- Derived/rebuildable state: `/opt/daisy-apps/content/surreal`
- Published head verified after j12zcontent repoint: `ce7530ac3c76`

`content-publish.service` pulls `j12zcontent`, runs `just validate`, and builds a filtered release from the repo `.kiwiignore` policy. Releases are staged under `/opt/daisy-apps/content/serve-root-releases/<commit>` with a manifest of file checksums, then activated by an atomic `serve-root` symlink swap. The previous release remains available through `serve-root-previous` and `/opt/daisy-apps/content/scripts/content-publish-rollback.sh`. The periodic timer remains a recovery/fallback path every 10 minutes; the primary path is the Gitea `content production release` workflow, which sends the exact validated `main` commit to `content-trigger-publish.sh`. KiwiFS code/UI releases use the separate `content-code-release-activate.sh` path: the checksum and embedded `--version` are verified before an atomic `bin/kiwifs` swap, followed by API/UI smoke and rollback on failure. Publish and status scripts preflight Tailscale DNS for `host.tailnet.example` and `host.tailnet.example` via `/opt/daisy-apps/_shared/wait-tailscale-dns.sh`; the helper may restart only the local `tailscaled` service once when MagicDNS is stale. #528 removed the old fixed editorial-directory gate from the publish script so the filtered serve root can follow the current source repo layout while still preventing technical path leakage.

## Backups

- Service: `content-restic-backup.service`
- Timer: `content-restic-backup.timer`
- Schedule: daily around `03:50 UTC` with `RandomizedDelaySec=5m`
- Repo: `rclone:gdrive_capsule:content`
- Snapshot host: `azalea`
- Tags: `content`, `daisy`
- Source: `/opt/daisy-apps/content/backup-source`
- Pre-backup: `/opt/daisy-apps/content/prepare-backup-source.sh`
- Verified snapshots: `fa3091d3` before native migration, `286bad88` after native migration, `36dbac5e` after the j12zcontent build repoint, `f3437267` after the shared Restic contract rollout

The backup source intentionally contains the published tree, KiwiFS state, derived state, and metadata. The canonical Markdown checkout remains Git-backed and is not the primary backup source. The pre-backup hook is declared in `backup/config.yaml` and installed through the managed `99-daisy-restic-pre-backup.conf`; the former runtime-only `prepare.conf` drift was removed by #668.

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

Podman/Buildah/crun were purged from `azalea` after the native migration validated. The old `content-proxy.service` placeholder was retired by #537 because KiwiFS binds `127.0.0.1:3011` directly.

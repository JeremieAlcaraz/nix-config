# Documents on Daisy

Documents Generator is restored from former `poppy` onto a dedicated lightweight LXC CT on `daisy`.

## Runtime

- Proxmox node: `daisy`
- CTID: `129`
- CT hostname: `lily`
- Tailscale IP observed: `192.0.2.20`
- Tailscale DNS observed: `host.tailnet.example`
- Public service: `svc:documents` / `https://host.tailnet.example/`
- Runtime: native Node.js systemd service, with local `socat` proxy
- Local app port: `3013` -> native app `127.0.0.1:3006`
- Source: `documents-generator` commit `335a4d6c2bc9c3ce0a62523ac8825d6d0402eb28`
- Runtime path: `/opt/daisy-apps/documents/app`
- Playwright browsers: `/opt/daisy-apps/documents/ms-playwright`

#506 replaced the Podman runtime with native Node.js on `lily` and purged Podman/Buildah/crun from the CT. The #498 registry-pinned image remains recorded in `release.conf` only as rollback reference.

## Data

- Generated artifacts: `/opt/daisy-apps/documents/generated`
- Native env: `GENERATED_ARTIFACTS_DIR=/opt/daisy-apps/documents/generated`
- `GEMINI_API_KEY` is intentionally blank in the restored production env.

## Backups

- Service: `documents-restic-backup.service`
- Timer: `documents-restic-backup.timer`
- Schedule: daily around `04:00 UTC` with `RandomizedDelaySec=5m`
- Source: `/opt/daisy-apps/documents/generated`
- Repo: `rclone:gdrive_capsule:documents`
- Snapshot host: `lily`
- Tags: `documents`, `daisy`
- Verified snapshot: `e0982cbb`

## Checks

```bash
just daisy-native-node-deploy documents lily       # dry-run redeploy plan
just daisy-native-node-deploy documents lily apply # rebuild/redeploy from release.conf
just daisy-app-check documents lily
just daisy-app-restic-status documents lily
curl -s -o /dev/null -w 'root=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
curl -s -o /dev/null -w 'health=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/api/health
```

Expected result: HTTP `200`, TLS `verify=0`.

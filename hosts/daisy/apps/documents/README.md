# Documents on Daisy

Documents Generator is restored from former `poppy` onto a dedicated lightweight LXC CT on `daisy`.

## Runtime

- Proxmox node: `daisy`
- CTID: `129`
- CT hostname: `lily`
- Tailscale IP observed: `192.0.2.20`
- Tailscale DNS observed: `host.tailnet.example`
- Public service: `svc:documents` / `https://host.tailnet.example/`
- Runtime: rootful Podman inside the CT, with local `socat` proxy
- Local app port: `3013` -> app `3006` on host network
- Current image: `host.tailnet.example/jeremiealcaraz/documents-generator:main@sha256:fab9e401a291be039d98d64eeaad76cd347df653eff7b195f58cc7986a19a0d2`

The temporary local image patch has been replaced by a registry-pinned immutable image built on the native Tulip large runner.

## Data

- Generated artifacts: `/opt/daisy-apps/documents/generated`
- Container mount: `/data/generated`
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
just daisy-app-check documents lily
just daisy-app-restic-status documents lily
curl -s -o /dev/null -w 'root=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
curl -s -o /dev/null -w 'health=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/api/health
```

Expected result: HTTP `200`, TLS `verify=0`.

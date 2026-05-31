# prompt-lib-img legacy runtime

`prompt-lib-img` is intentionally kept as a **legacy / rollback-only** runtime for the Imagia migration.

Current canonical service:

- public URL: `https://host.tailnet.example/`
- systemd unit: `imagia.service`
- app path: `/root/apps/imagia`
- Garage bucket: `imagia`
- Restic repo: `rclone:gdrive_capsule:imagia`
- image registry: `host.tailnet.example/jeremiealcaraz/imagia`

Legacy kept for rollback only:

- systemd unit: `prompt-lib-img.service`
- local URL: `http://127.0.0.1:3006`
- app path: `/root/apps/prompt-lib-img`
- Garage bucket: `prompt-lib-img`
- Restic repo: `rclone:gdrive_capsule:prompt-lib-img`
- backup timer: `prompt-lib-img-restic-backup.timer`
- image registry: `host.tailnet.example/jeremiealcaraz/prompt-lib-img`

The public Tailscale alias `svc:prompt-lib-img` has been retired. Do not restore it unless explicitly performing a rollback:

```bash
just ts-service-add prompt-lib-img poppy 3006 tag:newmachine
```

Do not delete, stop, disable, or clean up this legacy runtime/data/bucket/repo/timer without a dedicated issue and explicit confirmation.

# APP_NAME

## Role

Describe what this app/service does and whether it is restored from `poppy`, newly created, or postponed.

## Runtime

- CT hostname: `APP_NAME` or another explicit flower name
- Preferred runtime: `process-compose`
- Fallback runtime: Podman/nerdctl only if needed
- Local port: `APP_PORT`
- Tailscale service: `svc:APP_NAME` when published

## Data

- Persistent paths:
  - `/var/lib/APP_NAME`
- Backup source:
  - TODO
- Restore command:
  - TODO

## Checks

```bash
./check.sh
```

## Cutover

Do not publish or repoint Tailscale until the CT-local smoke check and backup/restore path are validated.

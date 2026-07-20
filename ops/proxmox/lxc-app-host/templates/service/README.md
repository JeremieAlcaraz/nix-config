# APP_NAME

## Role

Describe what this app/service does and whether it is restored from `poppy`, newly created, or postponed.

## Runtime

- CT hostname: `APP_NAME` or another explicit flower name
- Preferred runtime: `process-compose`
- Fallback runtime: Podman/nerdctl only if needed
- Local port: `APP_PORT`
- Tailscale service: `svc:APP_NAME` when published

## Secrets

`secrets/APP_NAME.yaml.example` contains placeholders only. Create the real workload manifest explicitly with SOPS at `services/APP_NAME/secrets/APP_NAME.yaml`; never commit a plaintext copy.

## Data

- Persistent paths:
  - `/var/lib/APP_NAME`
- Backup source:
  - TODO
- Restore command:
  - TODO

## Native Node deployment notes

When using `just daisy-native-node-deploy`, declare non-secret source/runtime settings in `release.conf`.

If this app replaces an old placeholder/proxy unit, use `NATIVE_NODE_RETIRED_SERVICE_UNITS` with basename-only `*.service` values that are not also listed in `NATIVE_NODE_SERVICE_UNITS`. The deploy helper will stop, disable, and remove those obsolete units during `apply` without requiring the retired unit files to stay in this directory.

## Checks

```bash
./check.sh
```

## Cutover

Do not publish or repoint Tailscale until the CT-local smoke check and backup/restore path are validated.

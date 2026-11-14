# Twenty on Gardenia

Gardenia owns the Twenty CRM declaration restored from former `poppy` into Daisy CT126. The CT is intentionally stopped; this document records the preserved runtime and a future approved resume path.

## Runtime

- Proxmox node: `daisy`
- CTID: `126`
- CT hostname: `gardenia`
- LAN IP observed: `192.0.2.10`
- Tailscale IP observed: `192.0.2.20`
- Tailscale DNS observed: `host.tailnet.example`
- Public service: `svc:twenty` / `https://host.tailnet.example/`
- Runtime: rootful Podman + `podman-compose` inside the CT; migration deferred to a dedicated Twenty task
- Internal app IP/port: `10.89.20.10:3000`
- Local proxy: `twenty-proxy.service` exposes `127.0.0.1:3000` for Tailscale Serve
- Public/local app port: `3000`

The CT uses the flower hostname `gardenia`; the application name remains only the Tailscale service name `svc:twenty`.

## Runtime decision

Twenty remains containerized for now. It is a stateful multi-service CRM stack with Postgres, Redis, server/worker behavior, persistent volumes, and transaction-safe backup requirements. Migrating it away from Podman is intentionally not part of broad Daisy cleanup; it needs a separate migration issue with database dump/restore, server local-storage handling, rollback, and extended validation. See `docs/reference/containerized-runtime-exceptions.md`.

## Images

- `docker.io/twentycrm/twenty:v1.18.1@sha256:eecaa506a4158833160f164b89a5c0a1c47dc347e74832339884fe26aeae17dd`
- `docker.io/library/postgres:16@sha256:67d92986b34dce02e7a8fc0c3cbed2f905356d74c8e52b96b898e48b18e20018`
- `docker.io/library/redis:7-alpine@sha256:b1addbe72465a718643cff9e60a58e6df1841e29d6d7d60c9a85d8d72f08d1a7`

## Data

- Podman volumes:
  - `twenty_twenty-db-data`
  - `twenty_twenty-server-data`
- Restored snapshot: `94a13f1f`
- Restored snapshot date: `2026-07-06T09:51:56Z`
- Former source paths:
  - `/var/lib/containers/storage/volumes/twenty_twenty-db-data/_data`
  - `/var/lib/containers/storage/volumes/twenty_twenty-server-data/_data`

Secrets live only on the CT in `/opt/daisy-apps/twenty/.env` and are not committed.

## Backups

When Gardenia is running under an approved operation, Twenty is backed up by the declared Daisy-managed Restic timer. The timer is currently inactive because CT126 is intentionally stopped:

- Service: `twenty-restic-backup.service`
- Timer: `twenty-restic-backup.timer`
- Schedule: daily around `03:30 UTC` with `RandomizedDelaySec=5m`
- Source: `/opt/daisy-apps/twenty/backup-source`
- Repo: `rclone:gdrive_capsule:twenty`
- Snapshot host: `gardenia`
- Tags: `twenty`, `daisy`
- Verified transaction-safe snapshot: `67876b17`

Before restic runs, `prepare-backup-source.sh` creates:

- `db/default.dump`: PostgreSQL custom-format dump from `twenty-db`;
- `db/default-schema.sql`: schema-only dump for quick inspection;
- `server-local-storage/`: rsynced Twenty server local-storage volume;
- `metadata/backup-manifest.txt`: non-secret restore metadata.

The older volume-level Gardenia snapshot `efad5780` is retained as an extra safety snapshot from the initial restore.

Status check:

```bash
just daisy-app-restic-status twenty gardenia
```

## Checks

Normal read-only validation must not start Gardenia:

```bash
just host-provision gardenia check
just host-check gardenia
```

The following application checks are reserved for an explicitly approved resume:

Inside or via SSH to the CT:

```bash
systemctl is-active twenty.service twenty-proxy.service
podman ps
curl -s -o /dev/null -w 'health=%{http_code}\n' http://127.0.0.1:3000/healthz
curl -s -o /dev/null -w 'local=%{http_code}\n' http://127.0.0.1:3000/
tailscale status --self
```

External smoke test:

```bash
curl -s -o /dev/null -w 'http=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
```

Expected result: HTTP `200`, TLS `verify=0`.

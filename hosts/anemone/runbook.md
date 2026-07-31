# Runbook — Anemone

## Purpose

Operate CT132 as the dedicated MimiFit PocketBase host without mixing the Daisy hypervisor, Anemone guest and MimiFit workload declarations.

## Runtime contract

- CT132 runs on Proxmox node `daisy`.
- Resources: 2 vCPU, 2048 MiB RAM, 2048 MiB swap, sparse 100 GiB ZFS rootfs.
- SSH access is Tailscale-only.
- PocketBase `0.39.9` runs natively as `mimifit-pocketbase.service`.
- Service user: non-login `mimifit`.
- Bind: loopback-only `127.0.0.1:8090`.
- Private endpoint: `https://host.tailnet.example/`.
- Tailscale publication: `svc:mimifit-pocketbase` HTTPS 443 to loopback port 8090.
- Persistent data: `/var/lib/mimifit/pb_data`.
- Docker, Podman, containerd and nested OCI runtimes are forbidden.

## Deploy or converge

Review the read-only plan:

```bash
just anemone-apply
```

Apply only after explicit approval:

```bash
just anemone-apply apply
```

The apply flow verifies the pinned MimiFit Git commit and PocketBase Linux checksum, stages an immutable release, applies migrations explicitly, switches `/opt/mimifit/current` atomically, enables systemd and validates local health.

A repeated apply of the same release is supported and preserves `pb_data`. Before changing a release with persistent state, the apply flow starts the encrypted backup service and requires a fresh successful snapshot ID before candidate installation or migration.

## Verify

```bash
just anemone-check
```

Expected results:

- placement, resources, OS and Tailscale identities match inventory;
- `mimifit-pocketbase.service` is enabled and active as user `mimifit`;
- `/api/health` returns HTTP 200 locally;
- only `127.0.0.1:8090` listens;
- the #145 migration is applied exactly once;
- no test fixture migration, real recovery/application user or personal record exists;
- the only superuser is the sealed `bootstrap-disabled@example.invalid` placeholder with a discarded random password;
- `svc:mimifit-pocketbase` is the only Tailscale Serve mapping and targets `http://127.0.0.1:8090`;
- no Tailscale Funnel or OCI runtime exists;
- the encrypted Restic timer is enabled and active;
- the latest off-host snapshot is less than 36 hours old and matches the recorded success marker.

## Logs

```bash
tailscale ssh root@anemone 'journalctl -u mimifit-pocketbase.service -n 100 --no-pager'
```

Logs must not contain passwords or auth tokens.

## Restart validation

```bash
tailscale ssh root@anemone 'systemctl restart mimifit-pocketbase.service'
just anemone-check
```

For a CT reboot:

```bash
ssh root@daisy 'pct reboot 132'
# wait for Tailscale SSH, then:
just anemone-check
```

## Rollback

The active release is an atomic symlink:

```text
/opt/mimifit/current -> /opt/mimifit/releases/<release-id>
```

If candidate startup or health fails, `apply.sh` restores the previous symlink and restarts the previous service automatically when one exists.

Manual rollback using the verified backup contract:

1. stop `mimifit-pocketbase.service`;
2. verify or restore the compatible `pb_data` snapshot;
3. point `/opt/mimifit/current` to the previous release;
4. restart the service;
5. run `just anemone-check`.

Never delete or replace `/var/lib/mimifit/pb_data` implicitly.

### Private endpoint rollback

Drain and remove only the MimiFit service endpoint, never the complete Serve
configuration:

```bash
just ts-service-drain mimifit-pocketbase root@anemone
just ts-service-drain mimifit-pocketbase root@anemone apply
```

PocketBase remains healthy on loopback. Restore the declaration only through:

```bash
just ts-service-add mimifit-pocketbase root@anemone 8090 tag:newmachine
just anemone-check
```

Do not use `tailscale serve reset`, `tailscale up --reset` or Funnel.

## Backup and restore

```bash
just anemone-backup-setup                 # read-only plan
just anemone-backup-setup apply anemone   # converge credentials and units
just anemone-backup-now anemone           # explicit snapshot
just anemone-restore-smoke                 # read-only plan
just anemone-restore-smoke apply anemone   # isolated rehearsal
```

The daily timer retains 7 daily and 4 weekly encrypted snapshots off the CT. The restore smoke validates every restored file and SQLite fact, starts a temporary loopback-only PocketBase, and confirms the production PID, release and database inode remain unchanged. Production replacement is intentionally manual and requires separate explicit approval.

See `services/mimifit/backup/README.md` for the complete contract.

## Destruction

Deleting CT132, releases or data requires a dedicated operation, a verified backup and explicit user approval.

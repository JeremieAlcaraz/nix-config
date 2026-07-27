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
- Persistent data: `/var/lib/mimifit/pb_data`.
- No Tailscale Serve or `svc:*` publication exists.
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

A repeated apply of the same release is supported and preserves `pb_data`. Changing release while persistent state exists is blocked until #147 configures and rehearses backup/restore.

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
- no Tailscale publication or OCI runtime exists;
- backup remains required and visibly unconfigured.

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

Manual rollback after #147 has provided a verified backup:

1. stop `mimifit-pocketbase.service`;
2. verify or restore the compatible `pb_data` snapshot;
3. point `/opt/mimifit/current` to the previous release;
4. restart the service;
5. run `just anemone-check`.

Never delete or replace `/var/lib/mimifit/pb_data` implicitly.

## Backup gate

Issue #147 must set `backup.configured: true` only after encrypted off-host backup and isolated restore evidence exist. Until then, do not create real accounts, personal data or service publication.

## Destruction

Deleting CT132, releases or data requires a dedicated operation, a verified backup and explicit user approval.

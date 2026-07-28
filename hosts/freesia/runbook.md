# Freesia reconstruction runbook

Freesia is Daisy CT125 and owns the Homarr dashboard. The Podman runtime, pinned image digest and `/opt/daisy-apps/dashboard/appdata` layout are intentional exceptions. The CT runs Debian 13: Podman's `overlay` graph driver over ZFS requires the kernel/Podman support shipped there, while Debian 12's stock Podman needs an explicit `fuse-overlayfs` graph driver override to run at all.

## Normal checks

```bash
just host-provision freesia check
just host-check freesia
```

## Approved reconstruction

1. Verify the inventory, backup and pinned digest in `services/dashboard/release.conf`.
2. Run provisioning and apply in their default dry-run modes.
3. Provision with `just host-provision freesia apply`.
4. Provide the approved remote env replacement only if necessary:
   `HOST_RUNTIME_ENV_FILE=/secure/dashboard.env just host-apply freesia apply`.
5. Restore appdata following `services/dashboard/backup/README.md`.
6. Run `just host-check freesia` and verify `dashboard-restic-backup.timer`.

Rollback restores the previous appdata and image pin. Do not reinterpret this inventory promotion as authorization to replace Homarr or convert its runtime.

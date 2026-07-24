# Runbook — Anemone

## Purpose

Operate CT132 as the dedicated MimiFit PocketBase host without mixing the Daisy hypervisor, Anemone guest and MimiFit workload declarations.

## Current runtime contract

- CT132 runs on Proxmox node `daisy`.
- The host is a full clone of Seedling CT106, originally created on `crocus` and migrated empty to Daisy.
- Resources are 2 vCPU, 2048 MiB RAM, 2048 MiB swap and a sparse 100 GiB `local-zfs` rootfs.
- SSH access is Tailscale-only.
- PocketBase and application data are not deployed.
- No Tailscale Serve or `svc:*` publication exists.
- Nested Docker, Podman, containerd and OCI application runtimes are forbidden.

## Read-only checks

```bash
just anemone-check
```

The check verifies placement, resources, identities, base services, the absence of OCI runtimes, the absence of a listener on port 8090 and the absence of Tailscale Serve configuration.

## Reconstruction

1. Run `just anemone-provision` and review the dry-run.
2. Obtain explicit approval before `just anemone-provision apply`.
3. Confirm CT132 is running on Daisy with `just anemone-check`.
4. Implement and review `scripts/apply.sh` in the dedicated MimiFit deployment issue.
5. Flip `backup.required` to `true`, then declare and restore-test the backup contract before creating personal data or publishing a service (#639 keeps it `false` only while nothing is deployed).
6. Apply the native PocketBase systemd deployment explicitly.
7. Restore data if a validated backup exists.
8. Re-run `just anemone-check` and workload-specific checks.

## Rollback

Issue #588 changes repository ownership only, so its rollback is a Git revert. It does not require a CT restart, data copy, Proxmox migration, Tailscale change or Notion update.

After a future runtime deployment, rollback must use the version and data procedure documented under `services/mimifit/backup/README.md`; do not destroy or recreate CT132 implicitly.

## Destruction

Destruction is not automated. Deleting CT132 or its data requires a dedicated operation, a verified backup and explicit user approval.

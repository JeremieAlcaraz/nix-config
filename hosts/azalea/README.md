# Azalea

`azalea` is the retired historical Content artifact host. Daisy CT 128 is absent; Bluebell is canonical.

## Identity

- Hypervisor: `daisy`
- CTID: `128`
- Runtime: Debian 12 LXC
- Archived workload declaration: `services/content/` (`runtime: none`; reconstruction evidence only)
- Historical Tailscale route: `svc:content` → `azalea:3011` (retired; the active service points to Bluebell)
- Runtime data: `/opt/daisy-apps/content`, `/opt/daisy-apps/content/knowledge`, `/opt/daisy-apps/content/serve-root`

## Safe commands

```bash
just host-provision azalea       # read-only provisioning plan
just host-provision azalea check # remote read-only LXC drift check
just host-apply azalea           # dry-run by default
just host-check azalea           # read-only remote check
```

## Retirement

CT 128 was gracefully stopped after `svc:content` moved to Bluebell, then deleted without purging backups. The latest pre-destruction Restic snapshot is `41b9e923363e…`; its 198 files were restored and checksum-validated under `/var/tmp` without replacing active data. The historical artifact workflows are inactive and preserved only as rollback documentation in `j12zcontent`.

Do not recreate the CT, purge Restic, remove its Tailscale identity or reconcile the Notion page without the corresponding explicit approval. Any exceptional reconstruction must preserve Bluebell as the canonical service owner.

See [`runbook.md`](./runbook.md).

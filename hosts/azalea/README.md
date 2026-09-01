# Azalea

`azalea` is the stopped rollback host retained temporarily after canonical Content moved to Bluebell.

## Identity

- Hypervisor: `daisy`
- CTID: `128`
- Runtime: Debian 12 LXC
- Workload declaration: `services/content/`
- Historical Tailscale route: `svc:content` → `azalea:3011` (retired; the active service points to Bluebell)
- Runtime data: `/opt/daisy-apps/content`, `/opt/daisy-apps/content/knowledge`, `/opt/daisy-apps/content/serve-root`

## Safe commands

```bash
just host-provision azalea       # read-only provisioning plan
just host-provision azalea check # remote read-only LXC drift check
just host-apply azalea           # dry-run by default
just host-check azalea           # read-only remote check
```

## Retirement observation

CT 128 was gracefully stopped after `svc:content` moved to Bluebell. The latest pre-stop Restic snapshot is `41b9e923363e…`; its 198 files were restored and checksum-validated under `/var/tmp` without replacing active data. The historical artifact workflows are inactive and preserved only as rollback documentation in `j12zcontent`.

Do not start, destroy, purge, retag or reconcile the Notion page without the corresponding explicit approval. A rollback start must first verify that the canonical route is intentionally being moved away from Bluebell.

See [`runbook.md`](./runbook.md).

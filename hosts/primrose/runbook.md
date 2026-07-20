# Runbook — Primrose

## Purpose

Operate CT131 as the dedicated `cal-worker` host while keeping Daisy limited to hypervisor and shared deployment helpers.

## Runtime contract

- Proxmox parent: `daisy`
- CTID: `131`
- Workload path in the guest remains unchanged.
- Repository source: `hosts/primrose/services/cal-worker/`
- Runtime changes require an explicit apply after dry-run review.

## Commands

```bash
just host-apply primrose
just host-check primrose
```

## Reconstruction sequence

1. Confirm the old CT is absent or that destructive replacement has explicit approval.
2. Review `just host-provision primrose`; it is deliberately dry-run/refuse-only until a rebuild is approved.
3. Recreate unprivileged Debian 12 CT `131` on `daisy` from Seedling CT106 (`crocus` source), full clone on `local-zfs`.
4. Apply `1` core(s), `512 MB` RAM, `512 MB` swap and `8 GB` root disk.
5. Bootstrap Tailscale as `primrose` without changing the live identity while the current CT exists.
6. Run `just host-apply primrose`, explicitly selecting `apply` only after reviewing its dry-run.
7. Follow `services/cal-worker/backup/README.md` for reconstruction limits.
8. Run `just host-check primrose`.

## Repository-only rollback

Revert the promotion commit. No CT restart, data copy, Tailscale change or service mutation is required.

## Destruction

Destruction is not automated and requires explicit user approval plus verified backup state.

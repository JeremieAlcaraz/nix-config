# Runbook — Dahlia

## Purpose

Operate CT123 as the dedicated `imagia` host while keeping Daisy limited to hypervisor and shared deployment helpers.

## Runtime contract

- Proxmox parent: `daisy`
- CTID: `123`
- Workload path in the guest remains unchanged.
- Repository source: `hosts/dahlia/services/imagia/`
- Runtime changes require an explicit apply after dry-run review.

## Commands

```bash
just host-apply dahlia
just host-check dahlia
```

## Reconstruction sequence

1. Confirm the old CT is absent or that destructive replacement has explicit approval.
2. Review `just host-provision dahlia`; it is deliberately dry-run/refuse-only until a rebuild is approved.
3. Recreate unprivileged Debian 12 CT `123` on `daisy` from Seedling CT106 (`crocus` source), full clone on `local-zfs`.
4. Apply `1` core(s), `1024 MB` RAM, `512 MB` swap and `16 GB` root disk.
5. Bootstrap Tailscale as `dahlia` without changing the live identity while the current CT exists.
6. Run `just host-apply dahlia`, explicitly selecting `apply` only after reviewing its dry-run.
7. Restore the protected state following `services/imagia/backup/README.md`.
8. Run `just host-check dahlia` and verify the declared Tailscale service.

## Repository-only rollback

Revert the promotion commit. No CT restart, data copy, Tailscale change or service mutation is required.

## Destruction

Destruction is not automated and requires explicit user approval plus verified backup state.

# Runbook — Azalea

## Purpose

Operate CT128 as the dedicated `content` host while keeping Daisy limited to hypervisor and shared deployment helpers.

## Runtime contract

- Proxmox parent: `daisy`
- CTID: `128`
- Workload path in the guest remains unchanged.
- Repository source: `hosts/azalea/services/content/`
- Runtime changes require an explicit apply after dry-run review.

## Commands

```bash
just host-apply azalea
just host-check azalea
```

## Reconstruction sequence

1. Confirm the old CT is absent or that destructive replacement has explicit approval.
2. Review `just host-provision azalea`; it is deliberately dry-run/refuse-only until a rebuild is approved.
3. Recreate unprivileged Debian 12 CT `128` on `daisy` from Seedling CT106 (`crocus` source), full clone on `local-zfs`.
4. Apply `1` core(s), `1024 MB` RAM, `512 MB` swap and `16 GB` root disk.
5. Bootstrap Tailscale as `azalea` without changing the live identity while the current CT exists.
6. Run `just host-apply azalea`, explicitly selecting `apply` only after reviewing its dry-run.
7. Restore the protected state following `services/content/backup/README.md`.
8. Run `just host-check azalea` and verify the declared Tailscale service.

## Repository-only rollback

Revert the promotion commit. No CT restart, data copy, Tailscale change or service mutation is required.

## Destruction

Destruction is not automated and requires explicit user approval plus verified backup state.

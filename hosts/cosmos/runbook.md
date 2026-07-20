# Runbook — Cosmos

## Purpose

Operate CT127 as the dedicated `oss` host while keeping Daisy limited to hypervisor and shared deployment helpers.

## Runtime contract

- Proxmox parent: `daisy`
- CTID: `127`
- Workload path in the guest remains unchanged.
- Repository source: `hosts/cosmos/services/oss/`
- Runtime changes require an explicit apply after dry-run review.

## Commands

```bash
just host-apply cosmos
just host-check cosmos
```

## Reconstruction sequence

1. Confirm the old CT is absent or that destructive replacement has explicit approval.
2. Review `just host-provision cosmos`; it is deliberately dry-run/refuse-only until a rebuild is approved.
3. Recreate unprivileged Debian 12 CT `127` on `daisy` from Seedling CT106 (`crocus` source), full clone on `local-zfs`.
4. Apply `2` core(s), `2048 MB` RAM, `1024 MB` swap and `24 GB` root disk.
5. Bootstrap Tailscale as `cosmos` without changing the live identity while the current CT exists.
6. Run `just host-apply cosmos`, explicitly selecting `apply` only after reviewing its dry-run.
7. Restore the protected state following `services/oss/backup/README.md`.
8. Run `just host-check cosmos` and verify the declared Tailscale service.

## Repository-only rollback

Revert the promotion commit. No CT restart, data copy, Tailscale change or service mutation is required.

## Destruction

Destruction is not automated and requires explicit user approval plus verified backup state.

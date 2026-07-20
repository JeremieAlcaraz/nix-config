# Runbook — Tulip

## Purpose

Operate CT130 as the dedicated `gitea-large-runner` host while keeping Daisy limited to hypervisor and shared deployment helpers.

## Runtime contract

- Proxmox parent: `daisy`
- CTID: `130`
- Workload path in the guest remains unchanged.
- Repository source: `hosts/tulip/services/gitea-large-runner/`
- Runtime changes require an explicit apply after dry-run review.

## Commands

```bash
just host-apply tulip
just host-check tulip
```

## Reconstruction sequence

1. Confirm the old CT is absent or that destructive replacement has explicit approval.
2. Review `just host-provision tulip`; it is deliberately dry-run/refuse-only until a rebuild is approved.
3. Recreate unprivileged Debian 12 CT `130` on `daisy` from Seedling CT106 (`crocus` source), full clone on `local-zfs`.
4. Apply `4` core(s), `12288 MB` RAM, `1024 MB` swap and `96 GB` root disk.
5. Bootstrap Tailscale as `tulip` without changing the live identity while the current CT exists.
6. Run `just host-apply tulip`, explicitly selecting `apply` only after reviewing its dry-run.
7. Follow `services/gitea-large-runner/backup/README.md` for reconstruction limits.
8. Run `just host-check tulip`.

## Repository-only rollback

Revert the promotion commit. No CT restart, data copy, Tailscale change or service mutation is required.

## Destruction

Destruction is not automated and requires explicit user approval plus verified backup state.

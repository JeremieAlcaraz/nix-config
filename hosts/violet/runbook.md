# Runbook — Violet

## Purpose

Operate CT121 as the dedicated `memos` host while keeping Daisy limited to hypervisor and shared deployment helpers.

## Runtime contract

- Proxmox parent: `daisy`
- CTID: `121`
- Workload path in the guest remains unchanged.
- Repository source: `hosts/violet/services/memos/`
- Runtime changes require an explicit apply after dry-run review.

## Commands

```bash
just host-apply violet
just host-check violet
```

## Reconstruction sequence

1. Confirm the old CT is absent or that destructive replacement has explicit approval.
2. Review the read-only plan with `just host-provision violet`.
3. When CT `121` is absent, set `LXC_TAILSCALE_AUTHKEY_FILE=/secure/tailscale-authkey` and run `just host-provision violet apply`. The provider creates an unprivileged Debian 12 CT directly on `daisy` from `debian-12-standard_12.12-1_amd64.tar.zst` with a `16 GB` `local-zfs` rootfs.
4. Provisioning converges `1` core(s), `1024 MB` RAM, `512 MB` swap, nesting, tun, network, tags, onboot and protection. Unsafe identity, rootfs or unprivileged drift is refused rather than changed in place.
5. Review `just host-apply violet`. On a fresh CT, provide only the required local secret files:

- `HOST_RESTIC_PASSWORD_FILE=/secure/restic-password` when the CT does not already hold `/root/.config/restic/password`.

6. Run `just host-apply violet apply`; existing CT-local secret files and mutable data are preserved unless replacement is explicitly requested.
7. Restore the protected state following `services/memos/backup/README.md`.
8. Run `just host-check violet` and verify the declared Tailscale service.


## Repository-only rollback

Revert the promotion commit. No CT restart, data copy, Tailscale change or service mutation is required.

## Destruction

Destruction is not automated and requires explicit user approval plus verified backup state.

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
2. Review the read-only plan with `just host-provision cosmos`.
3. When CT `127` is absent, set `LXC_TAILSCALE_AUTHKEY_FILE=/secure/tailscale-authkey` and run `just host-provision cosmos apply`. The provider creates an unprivileged Debian 12 CT directly on `daisy` from `debian-12-standard_12.12-1_amd64.tar.zst` with a `24 GB` `local-zfs` rootfs.
4. Provisioning converges `2` core(s), `2048 MB` RAM, `1024 MB` swap, nesting, tun, network, tags, onboot and protection. Unsafe identity, rootfs or unprivileged drift is refused rather than changed in place.
5. Review `just host-apply cosmos`. On a fresh CT, provide only the required local secret files:

- `HOST_RUNTIME_ENV_FILE=/secure/oss.env` when `/opt/daisy-apps/oss/.env` is absent or intentionally replaced.
- `HOST_RESTIC_PASSWORD_FILE=/secure/restic-password` when the CT does not already hold `/root/.config/restic/password`.

6. Run `just host-apply cosmos apply`; existing CT-local secret files and mutable data are preserved unless replacement is explicitly requested.
7. Restore the protected state following `services/oss/backup/README.md`.
8. Run `just host-check cosmos` and verify the declared Tailscale service.


## Repository-only rollback

Revert the promotion commit. No CT restart, data copy, Tailscale change or service mutation is required.

## Destruction

Destruction is not automated and requires explicit user approval plus verified backup state.

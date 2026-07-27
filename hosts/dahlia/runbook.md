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
2. Review the read-only plan with `just host-provision dahlia`.
3. When CT `123` is absent, set `LXC_TAILSCALE_AUTHKEY_FILE=/secure/tailscale-authkey` and run `just host-provision dahlia apply`. The provider creates an unprivileged Debian 13 CT directly on `daisy` from `debian-13-standard_13.6-1_amd64.tar.zst` with a `16 GB` `local-zfs` rootfs. Debian 13 is required because the pinned Imagia dependency set requires Node.js 20, while Debian 12 provides Node.js 18.
4. Provisioning converges `1` core(s), `1024 MB` RAM, `512 MB` swap, nesting, tun, network, tags, onboot and protection. Unsafe identity, rootfs or unprivileged drift is refused rather than changed in place.
5. Review `just host-apply dahlia`. On a fresh CT, provide only the required local secret files:

- `HOST_RUNTIME_ENV_FILE=/secure/imagia.env` when `/opt/daisy-apps/imagia/.env` is absent or intentionally replaced.
- `HOST_RESTIC_PASSWORD_FILE=/secure/restic-password` when the CT does not already hold `/root/.config/restic/password`.

6. Run `just host-apply dahlia apply`; existing CT-local secret files and mutable data are preserved unless replacement is explicitly requested.
7. Restore the protected state following `services/imagia/backup/README.md`.
8. Run `just host-check dahlia` and verify the declared Tailscale service.


## Repository-only rollback

Revert the promotion commit. No CT restart, data copy, Tailscale change or service mutation is required.

## Destruction

Destruction is not automated and requires explicit user approval plus verified backup state.

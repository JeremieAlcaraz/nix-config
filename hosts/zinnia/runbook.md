# Runbook — Zinnia

## Purpose

Operate CT122 as the dedicated `inspiration` host while keeping Daisy limited to hypervisor and shared deployment helpers.

## Runtime contract

- Proxmox parent: `daisy`
- CTID: `122`
- Workload path in the guest remains unchanged.
- Repository source: `hosts/zinnia/services/inspiration/`
- Runtime changes require an explicit apply after dry-run review.

## Commands

```bash
just host-apply zinnia
just host-check zinnia
```

## Reconstruction sequence

1. Confirm the old CT is absent or that destructive replacement has explicit approval.
2. Review the read-only plan with `just host-provision zinnia`.
3. When CT `122` is absent, set `LXC_TAILSCALE_AUTHKEY_FILE=/secure/tailscale-authkey` and run `just host-provision zinnia apply`. The provider creates an unprivileged Debian 12 CT directly on `daisy` from `debian-12-standard_12.12-1_amd64.tar.zst` with a `16 GB` `local-zfs` rootfs.
4. Provisioning converges `1` core(s), `1024 MB` RAM, `512 MB` swap, nesting, tun, network, tags, onboot and protection. Unsafe identity, rootfs or unprivileged drift is refused rather than changed in place.
5. Review `just host-apply zinnia`. On a fresh CT, provide only the required local secret files:

- `HOST_RUNTIME_ENV_FILE=/secure/inspiration.env` when `/opt/daisy-apps/inspiration/.env` is absent or intentionally replaced.
- `HOST_RESTIC_PASSWORD_FILE=/secure/restic-password` when the CT does not already hold `/root/.config/restic/password`.

6. Run `just host-apply zinnia apply`; existing CT-local secret files and mutable data are preserved unless replacement is explicitly requested.
7. Restore the protected state following `services/inspiration/backup/README.md`.
8. Run `just host-check zinnia` and verify the declared Tailscale service.


## Repository-only rollback

Revert the promotion commit. No CT restart, data copy, Tailscale change or service mutation is required.

## Destruction

Destruction is not automated and requires explicit user approval plus verified backup state.

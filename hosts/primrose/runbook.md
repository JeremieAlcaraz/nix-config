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
2. Review the read-only plan with `just host-provision primrose`.
3. When CT `131` is absent, set `LXC_TAILSCALE_AUTHKEY_FILE=/secure/tailscale-authkey` and run `just host-provision primrose apply`. The provider creates an unprivileged Debian 12 CT directly on `daisy` from `debian-12-standard_12.12-1_amd64.tar.zst` with a `8 GB` `local-zfs` rootfs.
4. Provisioning converges `1` core(s), `512 MB` RAM, `512 MB` swap, nesting, tun, network, tags, onboot and protection. Unsafe identity, rootfs or unprivileged drift is refused rather than changed in place.
5. Review `just host-apply primrose`. On a fresh CT, provide only the required local secret files:

- Access to the encrypted `hosts/daisy/secrets/daisy.yaml` manifest for Calendar OAuth rendering.

6. Run `just host-apply primrose apply`; existing CT-local secret files and mutable data are preserved unless replacement is explicitly requested.
7. Follow `services/cal-worker/backup/README.md` for reconstruction limits.
8. Run `just host-check primrose`.


## Repository-only rollback

Revert the promotion commit. No CT restart, data copy, Tailscale change or service mutation is required.

## Destruction

Destruction is not automated and requires explicit user approval plus verified backup state.

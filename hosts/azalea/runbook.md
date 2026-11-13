# Runbook — Azalea

## Purpose

Preserve the exceptional reconstruction contract for retired CT128 without presenting Azalea as an active `content` host. Bluebell remains the canonical service owner.

## Archived runtime contract

- Proxmox parent: `daisy`
- CTID: `128`
- Historical workload path in the guest remains unchanged.
- Repository source: `hosts/azalea/services/content/` (`runtime: none`).
- Reconstruction or runtime changes require explicit approval after dry-run review.

## Commands

```bash
just host-apply azalea
just host-check azalea
```

## Reconstruction sequence

1. Confirm the old CT is absent or that destructive replacement has explicit approval.
2. Review the read-only plan with `just host-provision azalea`.
3. When CT `128` is absent, set `LXC_TAILSCALE_AUTHKEY_FILE=/secure/tailscale-authkey` and run `just host-provision azalea apply`. The provider creates an unprivileged Debian 12 CT directly on `daisy` from `debian-12-standard_12.12-1_amd64.tar.zst` with a `16 GB` `local-zfs` rootfs.
4. Provisioning converges `1` core(s), `1024 MB` RAM, `512 MB` swap, nesting, tun, network, tags, onboot and protection. Unsafe identity, rootfs or unprivileged drift is refused rather than changed in place.
5. Review `just host-apply azalea`. On a fresh CT, provide only the required local secret files:

- `HOST_RESTIC_PASSWORD_FILE=/secure/restic-password` when the CT does not already hold `/root/.config/restic/password`.

6. Run `just host-apply azalea apply`; existing CT-local secret files and mutable data are preserved unless replacement is explicitly requested.
7. Restore the protected state following `services/content/backup/README.md`.
8. Run `just host-check azalea` and verify that the canonical Tailscale service remains on Bluebell. Do not publish or transfer it to Azalea without a separate approved cutover.


## Repository-only rollback

Revert the promotion commit. No CT restart, data copy, Tailscale change or service mutation is required.

## Destruction

Destruction is not automated and requires explicit user approval plus verified backup state.

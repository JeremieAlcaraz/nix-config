# Runbook — Tulip

## Démarrage Proxmox

`spec.lxc.onboot: true` déclare le démarrage automatique. Vérification :
`just guest-onboot tulip check`. Convergence autorisée :
`just guest-onboot tulip apply tulip:130` (aucun redémarrage).

## Purpose

Operate CT130 as the dedicated native host-mode runner for both `large-runner` and `ubuntu-latest`, while keeping Daisy limited to hypervisor and shared deployment helpers.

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
2. Review the read-only plan with `just host-provision tulip`.
3. When CT `130` is absent, set `LXC_TAILSCALE_AUTHKEY_FILE=/secure/tailscale-authkey` and run `just host-provision tulip apply`. The provider creates an unprivileged Debian 13 CT directly on `daisy` from `debian-13-standard_13.1-2_amd64.tar.zst` with a `96 GB` `local-zfs` rootfs.
4. Provisioning converges `4` core(s), `12288 MB` RAM, `1024 MB` swap, nesting, tun, network, tags, onboot and protection. Unsafe identity, rootfs or unprivileged drift is refused rather than changed in place.
5. Review `just host-apply tulip`. On a fresh CT, provide only the required local secret files:

- `HOST_RUNTIME_ENV_FILE=/secure/gitea-large-runner.env` when `/root/runners/gitea-large-runner/runner.env` is absent or intentionally replaced.

6. Run `just host-apply tulip apply`; existing CT-local secret files and mutable data are preserved unless replacement is explicitly requested. The apply installs the standard host-tooling baseline and atomically adds `ubuntu-latest:host` plus `standard-runner-canary:host` while retaining rollback copies of the old registration.
7. Run the `standard-runner-canary` workflow before allowing ordinary `ubuntu-latest` traffic to depend on Tulip.
8. Follow `services/gitea-large-runner/backup/README.md` for reconstruction limits.
9. Run `just host-check tulip`.


## Repository-only rollback

Revert the promotion commit. No CT restart, data copy, Tailscale change or service mutation is required.

## Destruction

Destruction is not automated and requires explicit user approval plus verified backup state.

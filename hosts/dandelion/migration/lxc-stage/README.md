# Dandelion stage

`dandelion-stage` is the temporary NixOS LXC used to restore and validate Gitea before the identity-preserving cutover defined by #620.

## Identity

- Hypervisor: Daisy
- CTID: 134
- Runtime: NixOS 24.11 Proxmox LXC
- Resources: 2 vCPU, 3 GiB RAM, 1 GiB swap, 64 GiB local-zfs
- Temporary hostname/Tailscale identity: `dandelion-stage`
- Canonical identity `dandelion`: forbidden until #624
- `svc:gitea`: forbidden during staging

## Services

- native PostgreSQL 16;
- native Gitea 1.26 from nixpkgs-unstable;
- Actions, mail, cron and mirrors disabled;
- no Docker, Podman or nested OCI runtime;
- no production backup timer.

## Safe commands

```bash
just host-provision dandelion-stage
just host-provision dandelion-stage check
just host-apply dandelion-stage
just host-check dandelion-stage
```

Provision and apply default to dry-run. Runtime creation is blocked until #622 records three successful automatic Restic runs and the operator supplies exact confirmation plus secret files.

See [`runbook.md`](./runbook.md) and [`../cutover-contract.json`](../cutover-contract.json). The retired design document remains in Git history: `git show 5c6c55cc:docs/plans/GITEA-LXC-IDENTITY-CUTOVER.md`.

# Wisteria retirement evidence — 2026-08-17

## Decision

The user confirmed that Wisteria is retired after it had already been deprovisioned. It must not be reconstructed by the normal host workflow.

Historical identity:

- host: `wisteria`;
- hypervisor: Daisy;
- CTID: `154`;
- environment: sandbox;
- former role: experimental `iii` observability engine and Pi worker running in a nested microVM.

## Read-only runtime evidence

The final reconciliation on 2026-08-17 found:

- Daisy's LXC inventory contains no CTID 154 and no host named Wisteria;
- the visible Tailnet contains no Wisteria hostname or DNS identity;
- no runtime mutation was needed because the Proxmox and Tailscale identities were already absent.

## Data and reconstruction decision

The former inventory declared backups as neither required nor configured. No runtime volume remains available through the declared CT identity. Retirement therefore records no restore path and does not authorize recreation.

The former scripts, encrypted repository material and workload declarations are retained only as historical implementation evidence. They are outside the active inventory contract. Any credential revocation or secure archival decision is a separate security operation and must not be inferred from deleting repository files.

## Final contract

- lifecycle is `retired`, not `missing`;
- environment is `none`;
- workloads are empty;
- access is disabled;
- no backup, secret, provisioning or apply contract remains active;
- CTID 154 and the Wisteria name remain historical identities and must not be reused implicitly;
- any future revival requires an explicit reviewed inventory change before runtime provisioning.

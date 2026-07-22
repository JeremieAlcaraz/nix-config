# Foxglove retirement evidence — 2026-07-22

## Decision

The user explicitly approved final retirement and deprovisioning of Foxglove. It must not be reconstructed.

Historical identity:

- host: `foxglove`;
- legacy name: `surrealdb-poc`;
- hypervisor: Crocus;
- CTID: `109`;
- former role: experimental SurrealDB proof of concept.

## Read-only runtime evidence

The final check found:

- `pct list` / Proxmox LXC inventory contains no CTID 109;
- `/nodes/crocus/lxc/109/status/current` reports that `109.conf` does not exist;
- `local-zfs` rootdir inventory contains no `subvol-109-disk-*` or `basevol-109-disk-*`;
- the visible Tailnet contains no Foxglove hostname or DNS identity.

No destructive API call was necessary because the CT configuration, root volume and Tailscale identity were already absent.

## Data decision

The historical path `/var/lib/surrealdb/data.db` existed only inside the former proof-of-concept CT. No runtime volume remains and the user confirmed the proof of concept no longer needs to be retained or reconstructed.

## Final contract

- lifecycle is `retired`, not `missing`;
- workloads are empty;
- backup is not required;
- no secret or active access path is declared;
- the folder and stable Notion binding remain as historical identity records;
- reusing the `foxglove` name or CTID 109 for a new workload requires a separate reviewed decision.

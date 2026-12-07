# begonia

`begonia` is the durable remote development workspace for MimiCompo (epic infra#861): Git checkout, Pi in TUIOS, and the Vite/PocketBase runtime, with the Mac as a thin client.

## Identity

- Hypervisor: `daisy`
- CTID: `163`
- Runtime: Debian 12 LXC
- Workload source: `services/mimicompo/`

## Declarations

- `inventory.yaml`: Proxmox boundary and workloads `mimicompo` (app runtime) and `mimicompo-dev` (workspace).
- `capabilities.yaml`: local capabilities and the `mimicompo` workspace (common module, infra#862).
- `agents/mimicompo-agent.yaml`: Pi agent bound to the workspace.
- `secrets/README.md`: expected secrets; none are versioned yet.

## Safe commands

```bash
just host-provision begonia          # dry-run
just host-check begonia              # read-only
just workspace plan begonia mimicompo
just workspace attach begonia mimicompo
```

`just host-provision begonia apply` creates the CT and requires an explicit approval plus a single-use Tailscale key. `scripts/apply.sh` performs no mutation: the workspace goes through `just workspace`, and the app runtime through infra#873.

See [`runbook.md`](./runbook.md).

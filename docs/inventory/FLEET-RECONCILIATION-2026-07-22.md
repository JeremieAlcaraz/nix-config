# Fleet reconciliation evidence — 2026-07-22

Issue: #593

## Boundary

The fleet index was generated from the 41 v1 inventories after the canonical skeleton convergence. Live reconciliation queried Proxmox with `pvesh get` through SSH and Tailscale with `tailscale status --json` from Marigold. It performed no write, restart, lifecycle, Notion, service, data or secret mutation. No Nix command was run.

Live reports are intentionally written outside Git under `${XDG_STATE_HOME:-~/.local/state}/infra/fleet-reconciliation/` by default. This dated document records only the reviewed outcome; it does not turn observed state into a second inventory.

## Generated index

- Hosts: 41
- Workloads: 30
- Human index: `hosts/README.md`
- Machine-readable desired-state index: `hosts/fleet.json`

Both files are deterministic products of `hosts/*/inventory.yaml`. `just fleet-index-check` fails when either generated file drifts.

## Read-only result

Observed on 2026-07-22:

| Category | Count |
| --- | ---: |
| OK | 441 |
| Modeled drift | 0 |
| Observed/unsupported | 31 |
| Allow-listed | 1 |
| Fail | 0 |

The 31 observed values comprise the current Proxmox config digest for each LXC plus the critical Seedling template settings that inventory v1 does not model for templates: unprivileged mode, nesting, tun, bridge, IP mode, onboot, protection and stopped state. They are reported as observations, never silently treated as desired state.

The single allow-listed exception is Crocus VMID 111: Git calls the host `snowdrop`, while Proxmox still reports `ubuntu-vm-config`. The exception links to #613 and matches only that exact host/check/value combination.

No unknown Proxmox guest, missing declared Proxmox object, modeled resource drift or unresolved Tailscale identity drift was found.

## Commands

```bash
just fleet-index-generate
just fleet-index-check
just fleet-reconciliation-test
just fleet-reconcile
```

The reconciliation command accepts fixture files for offline tests and `--fail-on fail|drift` for stricter automation. Exceptions live in `scripts/inventory/reconciliation-exceptions.json` and require a reason plus tracked issue.

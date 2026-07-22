# Host skeleton convergence — 2026-07-21

Issue: #612

## Boundary

This migration changed repository layout only. It did not mutate Proxmox, Tailscale, Notion, services, secrets or persistent data. Runtime checks introduced here are read-only.

## Canonical result

All 41 v1 hosts now pass the kind-aware skeleton contract:

- `inventory.yaml` and `README.md` on every host;
- `runbook.md` on every active/template host;
- Nix configuration only on NixOS or nix-darwin hosts;
- one `services/<workload>/` owner root for every declared workload;
- host-specific machine entrypoints under `scripts/`;
- no empty capability directories required for visual uniformity.

The following root-owned workloads were moved or materialized below their machine owner: Aster AI worker, Bellflower Google Messages bridge, Calendula Reminderd, Camellia J12Z admin, Carnation Instagram bridge, Clover CLIProxyAPI, Dandelion Gitea, Foxglove SurrealDB PoC, Fuchsia Meta bridge, Hawthorn public gateway, Hyacinth Hermes gateway, Larkspur Matrix core, Magnolia Nix cache, Mimosa J12Z website, Myosotis monitoring, Orchid Android automation and Snowdrop dotfiles sandbox.

Acacia's host-specific provisioning helpers moved from `hosts/acacia/provision/` to `hosts/acacia/scripts/provision/`. Stable `just acacia-*` commands were preserved and every repository reference was updated, so no path alias is required.

## Legacy-detail preservation

The condensed inventories that existed before `ca2e14df` were compared against the resulting host trees. Their operational facts remain in current inventories, runbooks, scripts or workload README files:

| Host | Preserved detail boundary |
| --- | --- |
| Aster | `runbook.md`, `scripts/`, `services/ai-worker/` |
| Bellflower | `runbook.md`, `services/matrix-gmessages/README.md` |
| Calendula | `runbook.md`, `scripts/`, `services/reminderd/` |
| Camellia | `runbook.md`, `scripts/`, `services/j12z-admin/` |
| Carnation | `runbook.md`, `services/matrix-instagram/README.md` |
| Clover | `runbook.md`, `scripts/`, `services/cliproxyapi/` |
| Foxglove | `runbook.md`, `services/surrealdb-poc/README.md` |
| Fuchsia | `runbook.md`, `services/matrix-meta/README.md` |
| Hyacinth | `README.md`, `runbook.md`, `scripts/`, `services/hermes-gateway/` |
| Larkspur | `runbook.md`, `services/matrix-core/README.md` |
| Poppy | existing host runbooks, backup matrix and scripts |
| Seedling | existing template runbook and secret contract |

This includes legacy listeners, service names, task cleanup policy, data paths, runtime exclusions, backup boundaries and security constraints. No required fact is intentionally left only in Git history.

## Read-only checks

Active Proxmox guests and templates without a specialized checker now use `scripts/inventory/check-host-runtime.sh`, addressed by hypervisor and stable VMID/CTID. Proxmox nodes use their node status endpoint. Marigold uses a physical-host identity check. Orchid keeps its device-specific checker. Retired or missing objects retain an explicitly external/static boundary.

## Validation

```bash
just host-skeleton-check
just host-skeleton-test
just inventory-schema-check
just inventory-validator-test
just inventory-validate --strict
just secret-guardrails-check
just lxc-host-tooling-test
just secret-layout-test
just secret-atomic-write-test
```

A second skeleton pass is read-only and produces no repository diff.

## Runtime observations outside the migration scope

The new and existing read-only checks were exercised without applying runtime changes. The Proxmox boundary checks for Acacia, Bellflower, Carnation, Crocus, Dandelion, Fuchsia, Hawthorn, Iris, Larkspur, Magnolia, Marigold, Mimosa, Muscari, Myosotis, Seedling and Snowdrop passed. Calendula, Camellia, Clover and Hyacinth also passed their specialized checks.

Two pre-existing runtime observations remain deliberately unfixed by this repository-only story:

- Aster reports a synced Pi session directory under `/srv/pi-worker/runtime/agents/harness/pi/sessions/--root--`, which violates its runtime exclusion check. The check itself was corrected to stop creating `/srv/pi-worker/runs` and is now strictly read-only.
- Orchid is reachable through Tailscale and Termux SSH, but its ADB-over-Tailscale probe currently fails.

Neither observation was hidden or repaired through runtime mutation. Nix evaluation was not part of the final validation because every Nix command on Marigold requires separate explicit approval.

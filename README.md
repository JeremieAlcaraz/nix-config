# nix-config

Declarative source of truth for a personal homelab (Proxmox nodes, LXC containers, VMs and a Mac), described host by host and validated offline.

It started as a NixOS flake and grew into a **host-first, inventory-first, multi-runtime** repo: Nix stays the backend for NixOS, nix-darwin and Home Manager, but the fleet itself is described by a versioned inventory that also covers Debian, Ubuntu and Proxmox machines.

## What's inside

| Path | Role |
| --- | --- |
| `hosts/<host>/inventory.yaml` | Identity, lifecycle, placement, OS, resources and workloads of one machine (schema `inventory/v1`) |
| `hosts/<host>/` | Everything that configures or runs that machine: services, scripts, runbook |
| `nix/` | Shared NixOS / Home Manager modules and the flake outputs |
| `ops/`, `scripts/` | Cross-cutting tooling: Proxmox, development shells, deployment |
| `schemas/` | Versioned schemas for inventories and capabilities |
| `tests/` | Offline guardrails (inventory contracts, secret hygiene) |
| `docs/` | Architecture, decisions, runbooks (in French) |

## Principles

- **One host, one folder.** Anything that describes or operates a named machine lives in `hosts/<host>/`, NixOS or not.
- **Inventory first.** Machines are data; fleet-wide views are generated from it, never edited by hand.
- **Dry-run by default.** Provisioning and apply steps are separate, and commands that can change a machine only print their plan unless told otherwise.
- **Secrets never in Git.** Runtime secrets are encrypted with sops/age or fetched from a password manager at deploy time; this repository holds references only.
- **Agents welcome.** Hosts declare the AI agents and capabilities they run (`agents/*.yaml`, `capabilities.yaml`), so automation can reason about the fleet.

## Quick start

```bash
python3 scripts/inventory/validate-host-inventory.py --strict   # offline validation of the inventories
nix flake show                                                  # Nix systems
```

## License

[MIT](LICENSE)

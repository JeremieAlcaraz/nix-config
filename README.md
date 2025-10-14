# nix-config

Declarative source of truth for a personal homelab: **52 hosts** (Proxmox nodes, LXC containers, VMs, a Mac and a phone), described host by host, validated offline, and operated through one `justfile`.

It started as a NixOS flake and grew into a **host-first, inventory-first, multi-runtime** repo: Nix stays the backend for NixOS, nix-darwin and Home Manager, but the fleet itself is described by a versioned inventory that also covers Debian, Ubuntu and Proxmox machines.

## What's inside

| Path | Role |
| --- | --- |
| `hosts/<host>/inventory.yaml` | Identity, lifecycle, placement, OS, resources and workloads of one machine (schema `inventory/v1`) |
| `hosts/<host>/` | Everything that configures or runs that machine: services, scripts, runbook |
| `hosts/fleet.json` | Generated fleet index (34 LXC, 8 VMs, 4 Proxmox nodes…) |
| `nix/` | Shared NixOS / Home Manager modules and the flake outputs |
| `ops/`, `scripts/` | Cross-cutting tooling: Tailscale, Proxmox, Gitea, backups, agent tools |
| `schemas/` | Versioned schemas for inventories and capabilities |
| `tests/` | ~180 offline guardrails (inventory contracts, secret hygiene, generated views) |
| `docs/` | Architecture, decisions, runbooks (in French) |

## Principles

- **One host, one folder.** Anything that describes or operates a named machine lives in `hosts/<host>/`, NixOS or not.
- **Inventory first.** Machines are data; views such as `hosts/README.md` and `fleet.json` are generated from it, never edited by hand.
- **Dry-run by default.** Provisioning and apply steps are separate, and commands that can change a machine only print their plan unless told otherwise.
- **Secrets never in Git.** Runtime secrets are encrypted with sops/age or fetched from a password manager at deploy time; this repository holds references only.
- **Agents welcome.** Hosts declare the AI agents and capabilities they run (`agents/*.yaml`, `capabilities.yaml`), so automation can reason about the fleet.

## Quick start

```bash
just --list                 # every operation, grouped
just inventory-guardrails   # offline validation of inventories, views and secret hygiene
nix flake check             # Nix systems only
```

## License

[MIT](LICENSE)

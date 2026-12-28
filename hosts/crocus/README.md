# Crocus

Crocus is a first-class Proxmox node in the homelab cluster. It provides node-local ZFS capacity for VMs, LXCs and the Verbena NixOS template.

Guests are not declared inside this directory: each durable VM or container owns its own `hosts/<name>/inventory.yaml`. Relations are derived from `spec.placement.hypervisor`.

## Read-only check

```bash
just host-check crocus
```

See `runbook.md` for node maintenance boundaries. Guest lifecycle, storage mutation, Tailscale and service changes are outside routine repository convergence.

## Mémoire des VM (ballooning)

Crocus n'a pas de swap. Proxmox réduit à chaud les VM dont le minimum (`balloon`) est inférieur à `memory`
quand la RAM de l'hôte dépasse 80 %.

| VM | `memory` | `balloon` (minimum) | Note |
|---|---|---|---|
| `myosotis` (108) | 4096 | 3072 | depuis le 2026-12-28 ; pic mesuré à 2,3 Go sur 14 jours |
| `acacia` (133) | 8192 | 2048 | VM de développement, sans démarrage automatique |

Retour arrière pour Myosotis : `qm set 108 --balloon 4096`.

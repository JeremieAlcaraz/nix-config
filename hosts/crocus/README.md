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

## Arrêt automatique d'Acacia

`acacia-power` (source : `scripts/acacia-power.py`) allume et éteint la VM de développement depuis Crocus :
`acacia-power on | off [--force] | status`. Le timer `acacia-autostop.timer` lance `acacia-power auto` toutes les 30 minutes
et arrête proprement la VM après 3 h sans fichier modifié dans `/srv/j12zdotcom/repo`, ou après 1 h entre 22 h et 7 h.
Une VM qui vient de démarrer compte comme active. Si l'agent QEMU ne répond pas, la VM reste allumée et le service échoue.

```bash
hosts/crocus/scripts/install-acacia-power.sh dry-run
hosts/crocus/scripts/install-acacia-power.sh apply
```

Désactiver : `systemctl disable --now acacia-autostop.timer`.

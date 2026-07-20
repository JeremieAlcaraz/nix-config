# anemone

`anemone` est le host LXC privé réservé à PocketBase pour MimiFit.

## Identité déclarative

- CTID : `132`
- Hyperviseur : `crocus`
- Template : `seedling` (CT `106`)
- Clone : complet, indépendant du snapshot du template
- Ressources : 2 vCPU, 2 Gio RAM, 2 Gio swap, rootfs 100 Gio
- Lifecycle : `production`
- Accès : Tailscale SSH uniquement pour l'administration

Le nom `anemone` est partagé par Proxmox, le hostname Debian, Tailscale, le dossier `hosts/anemone/` et l'entrée Notion Machines.

## Limite de cette déclaration

Cette première étape ne déploie pas PocketBase et ne manipule aucune donnée MimiFit. Elle fournit uniquement le host de base reconstructible.

Le LXC Proxmox est l'unique frontière de conteneurisation. Docker, Podman, containerd et les runtimes OCI applicatifs sont interdits. PocketBase sera installé nativement et géré par systemd dans une issue ultérieure.

## Commandes

```bash
cd ~/code/infra
just anemone-provision
just anemone-check
just crocus-lxc-check
```

Voir [`runbook.md`](./runbook.md) pour la procédure et les critères de validation.

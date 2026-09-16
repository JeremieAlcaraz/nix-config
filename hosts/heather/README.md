# Heather

Heather est le LXC durable dédié au workspace live privé **Mimihome**. Le checkout canonique reste `~/Downloads/mimihome` sur Marigold ; le miroir Mutagen one-way est actif sous `/srv/mimihome/repo`, tandis que le runtime systemd + Process Compose reste strictement loopback derrière la publication privée déclarée `svc:mimihome`.

## Identité

- hyperviseur : Daisy ;
- CTID : `158` ;
- OS : Debian 12 depuis l’archive node-local épinglée ;
- ressources : 2 vCPU, 2048 Mio RAM, 512 Mio swap, 24 Gio ZFS ;
- identité Tailscale : `host.tailnet.example` ;
- environnement : `personal` ;
- workload : `services/mimihome/` ;
- service privé : `https://host.tailnet.example` ;
- inventaire humain : fiche Heather liée dans Notion Machines.

## Frontières

- cette déclaration possède la machine, pas le checkout éditable ;
- `/srv/mimihome/repo` est un miroir reconstructible et non éditable ;
- `/var/lib/mimihome` contient uniquement l’état durable ; #782 déclare son import atomique et son backup Restic chiffré ;
- `/var/cache/mimihome` contiendra les dépendances et caches reconstructibles ;
- aucun secret, `pb_data`, credential Pi ou fichier `.env` ne transitera par Mutagen ;
- l’apply runtime ne migre ni ne restaure aucune donnée et ne publie aucun service Tailscale ; #783 conserve cette mutation dans un workflow séparé.

## Commandes sûres

```bash
just host-provision heather        # dry-run repository-only
just host-apply heather            # dry-run du runtime supervisé
just host-check heather            # check machine + runtime live read-only
just mimihome-publication-apply    # plan Tailscale sans mutation
```

La création réelle exige, après commit et push de cette déclaration, une approbation séparée de la commande exacte `just host-provision heather apply` avec une auth key Tailscale fournie uniquement par fichier local.

Voir [`runbook.md`](./runbook.md), [`services/mimihome/README.md`](./services/mimihome/README.md) et le contrat [`services/mimihome/backup/README.md`](./services/mimihome/backup/README.md).

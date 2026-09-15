# Heather

Heather est le LXC durable dédié au workspace live privé **Mimihome**. Le checkout canonique reste `~/code/mimihome` sur Marigold ; les issues suivantes construiront un miroir Mutagen one-way sous `/srv/mimihome/repo`, puis un runtime systemd + Process Compose strictement loopback.

## Identité

- hyperviseur : Daisy ;
- CTID : `158` ;
- OS : Debian 12 depuis l’archive node-local épinglée ;
- ressources : 2 vCPU, 2048 Mio RAM, 512 Mio swap, 24 Gio ZFS ;
- identité Tailscale : `host.tailnet.example` ;
- environnement : `personal` ;
- workload : `services/mimihome/`.

## Frontières

- cette déclaration possède la machine, pas le checkout éditable ;
- `/srv/mimihome/repo` sera un miroir reconstructible et non éditable ;
- `/var/lib/mimihome` contiendra uniquement l’état durable ;
- `/var/cache/mimihome` contiendra les dépendances et caches reconstructibles ;
- aucun secret, `pb_data`, credential Pi ou fichier `.env` ne transitera par Mutagen ;
- le provisioning ne déploie pas Mimihome, ne restaure aucune donnée et ne publie aucun service Tailscale.

## Commandes sûres

```bash
just host-provision heather        # dry-run repository-only
just host-apply heather            # plan de la frontière de base
just host-check heather            # check live read-only après provisioning
```

La création réelle exige, après commit et push de cette déclaration, une approbation séparée de la commande exacte `just host-provision heather apply` avec une auth key Tailscale fournie uniquement par fichier local.

Voir [`runbook.md`](./runbook.md) et [`services/mimihome/README.md`](./services/mimihome/README.md).

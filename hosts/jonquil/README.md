# Jonquil

Jonquil est le LXC durable dédié au workspace live privé **Mimijob**. Le checkout canonique reste `~/Downloads/mimijob` sur Marigold ; le futur miroir Mutagen one-way vivra sous `/srv/mimijob/repo`, tandis que les données personnelles resteront hors miroir sous `/var/lib/mimijob`.

## Identité

- hyperviseur : Daisy ;
- CTID : `159` ;
- OS : Debian 12 depuis l’archive node-local épinglée ;
- ressources : 2 vCPU, 2048 Mio RAM, 512 Mio swap, 24 Gio ZFS ;
- identité Tailscale : `host.tailnet.example` ;
- environnement : `personal` ;
- workload : `services/mimijob/` ;
- futur service privé : `https://host.tailnet.example`.

## Frontières

- cette déclaration possède la machine, pas le checkout éditable ;
- infra #787 possédera le miroir Mutagen one-way ;
- infra #788 possédera systemd, Process Compose et le runtime loopback-only ;
- infra #789 importera les données PocketBase avec checksum et rollback ;
- infra #790 configurera Restic seulement après un restore isolé réussi ;
- infra #791 publiera `svc:mimijob` sans Funnel ;
- infra #792 créera la fiche Notion et renseignera son vrai `page_id` ;
- aucune de ces mutations applicatives n’appartient à infra #786.

## Commandes sûres

```bash
just host-provision jonquil        # dry-run repository-only
just host-apply jonquil            # plan sans runtime applicatif
just host-check jonquil            # contrôle machine live read-only
```

La création réelle exige, après commit et push de cette déclaration, une approbation séparée de la commande exacte `just host-provision jonquil apply` avec une auth key Tailscale fournie uniquement par fichier local.

Voir [`runbook.md`](./runbook.md), [`services/mimijob/README.md`](./services/mimijob/README.md) et le contrat de restauration futur [`services/mimijob/backup/README.md`](./services/mimijob/backup/README.md).

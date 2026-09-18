# Jonquil

Jonquil est le LXC durable dédié au workspace live privé **Mimijob**. Le checkout canonique reste `~/Downloads/mimijob` sur Marigold ; le miroir Mutagen one-way est actif sous `/srv/mimijob/repo`, tandis que les données personnelles restent hors miroir sous `/var/lib/mimijob`.

## Identité

- hyperviseur : Daisy ;
- CTID : `159` ;
- OS : Debian 12 depuis l’archive node-local épinglée ;
- ressources : 2 vCPU, 2048 Mio RAM, 512 Mio swap, 24 Gio ZFS ;
- identité Tailscale : `host.tailnet.example` ;
- environnement : `personal` ;
- workload : `services/mimijob/` ;
- service privé déclaré, activation en attente : `https://host.tailnet.example`.

## Frontières

- cette déclaration possède la machine, pas le checkout éditable ;
- infra #787 possède le miroir Mutagen one-way certifié ;
- infra #788 déclare systemd, Process Compose et le runtime loopback-only ;
- infra #789 a importé les données PocketBase avec checksum et rollback ;
- infra #790 a certifié Restic après un restore isolé réussi ;
- infra #791 déclare `svc:mimijob` sans Funnel, avec activation séparément approuvée ;
- infra #792 créera la fiche Notion et renseignera son vrai `page_id` ;
- aucune de ces mutations applicatives n’appartient à infra #786.

## Commandes sûres

```bash
just host-provision jonquil        # plan machine repository-only
just host-apply jonquil            # dry-run du runtime supervisé
just host-check jonquil            # contrôle machine + runtime read-only
just mimijob-runtime-check         # contrôle runtime ciblé
just mimijob-runtime-smoke         # récupération superviseur/enfants
```

La création réelle exige, après commit et push de cette déclaration, une approbation séparée de la commande exacte `just host-provision jonquil apply` avec une auth key Tailscale fournie uniquement par fichier local.

Voir [`runbook.md`](./runbook.md), [`services/mimijob/README.md`](./services/mimijob/README.md) et le contrat de restauration certifié [`services/mimijob/backup/README.md`](./services/mimijob/backup/README.md).

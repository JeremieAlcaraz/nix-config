# Jasmine

`jasmine` est le host LXC personnel et permanent de MimiRelation. Il fournit le workspace live canonique : code répliqué depuis Marigold, runtime hot reload supervisé et données PocketBase durables séparées. L’application est publiée uniquement dans le tailnet à [`https://host.tailnet.example/`](https://host.tailnet.example/).

## Identité

- hyperviseur : `daisy` ;
- CTID : `157` ;
- environnement : `personal` ;
- OS : Debian 12 ;
- ressources : 2 cores, 2048 Mio RAM, 512 Mio swap, 20 Gio `local-zfs` ;
- hostname / nœud Tailscale : `jasmine` ;
- workload : `services/mimirelation/` avec runtime déclaré `process-compose` ;
- lifecycle : `onboot=true`, `protection=false`, état attendu `running`.

Le CTID initialement envisagé, `156`, appartient désormais à Buttercup. Le planner durable a confirmé `157` libre dans Git et Proxmox, et ce changement a été explicitement approuvé.

## Frontières

- Marigold + Git reste l’unique source de vérité éditable ;
- `/srv/mimirelation/repo` est un miroir Mutagen reconstructible ;
- `/var/lib/mimirelation/pb_data` est persistant et doit être sauvegardé ;
- `/var/lib/mimirelation/runtime` et `/var/cache/mimirelation` sont reconstructibles ;
- aucune donnée, secret ou histoire Git ne doit entrer dans le miroir ;
- commits et pushes Git restent explicites.

## Commandes sûres

```bash
just host-provision jasmine       # plan local, aucune connexion distante
just host-provision jasmine check # contrôle Proxmox/Tailscale read-only
just host-apply jasmine           # plan de la frontière utilisateur/répertoires
just host-check jasmine           # contrôle read-only après provisioning/apply
```

Les modes `apply` sont séparément soumis à approbation. Le provisioning ne crée ni session Mutagen, ni service MimiRelation, ni restauration, ni route Tailscale.

## Dépendances de livraison

1. infra #731 : déclaration, provisioning et frontière host ;
2. infra #735 : miroir Mutagen ;
3. infra #732 : runtime systemd + Process Compose ;
4. infra #733 : données et backup ;
5. infra #734 : publication privée Tailscale via `svc:mimirelation`.

La page Notion Machines `jasmine` doit être créée par le synchroniseur déclaré, avec son vrai page ID relié à cet inventaire. Aucun identifiant n’est inventé manuellement.

Voir [`runbook.md`](./runbook.md) et [`services/mimirelation/README.md`](./services/mimirelation/README.md).

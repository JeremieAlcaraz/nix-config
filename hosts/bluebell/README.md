# Bluebell

`bluebell` est le host live privé canonique de J12Z Content et KiwiFS. Il sépare le code répliqué par Mutagen du contenu durable suivi par Git.

## Identité

- Hyperviseur : `daisy`
- CTID : `155`
- OS : Debian 12, LXC non privilégié
- Ressources : 2 vCPU, 2 Gio de RAM, 512 Mio de swap, 20 Gio sur `local-zfs`
- Identité Tailscale : `host.tailnet.example`
- Service privé : `https://host.tailnet.example` (`svc:content`)
- Accès : Tailscale SSH uniquement
- Workload : `services/content/`

## Frontières de données

```text
Marigold ~/code/j12zcontent
  ├─ Mutagen one-way-replica, /content ignoré
  │    └─ Bluebell /srv/j12zcontent/repo/apps/kiwifs   code et HMR destructibles
  └─ bundle initial sans credential
       └─ Bluebell /var/lib/content/repo/content       workspace Git durable
```

- `/srv/j12zcontent/repo` est un miroir runtime destructible. Son ancien sous-répertoire `content/` reste intact et read-only pour le rollback.
- `/var/lib/content/repo` est le checkout Git durable. Il n’est jamais alimenté par Mutagen.
- `/var/lib/content/runtime` contient uniquement l’état KiwiFS reconstruisible.
- `/var/cache/content` contient les caches reconstruisibles.
- Git/Gitea est l’autorité durable du contenu ; Git sync ne remplace pas un backup.

L’issue #761 maintient `KIWIFS_VERSIONING=none` et le workspace durable read-only. L’ouverture des écritures, le credential minimal et la synchronisation distante appartiennent au cutover séparément approuvé #763.

## Commandes sûres

```bash
just content-workspace-plan       # aucun SSH ni bundle
just content-sync-migrate         # dry-run des profils Mutagen
just host-apply bluebell          # plan runtime uniquement
just content-sync-status
just content-runtime-status
just content-runtime-check
```

Mutations séparées, uniquement après commit/push et approbation exacte :

```bash
just content-workspace-apply
just content-sync-migrate apply content-code-only
just host-apply bluebell apply
```

Rollback Mutagen déclaré, sans suppression de session ni de données :

```bash
just content-sync-migrate rollback restore-legacy
```

Aucun de ces flux ne modifie Tailscale Serve. Les listeners restent sur loopback et aucun Funnel n’est autorisé.

## Reconstruction et sauvegarde

Le code, les dépendances et les caches sont reconstructibles. Le workspace Content est reconstruit depuis Git/Gitea ; le bundle sert uniquement au bootstrap sans credential. Les credentials ne vivent ni dans l’inventaire, ni dans les unités systemd, ni dans les bundles.

Voir [`runbook.md`](./runbook.md).

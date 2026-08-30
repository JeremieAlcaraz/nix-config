# OSS Observatory personal-live sur Cosmos

OSS Observatory est l’application privée canonique de Jérémie. Cosmos reste le host LXC dédié (`daisy`, CT 127), mais la livraison quotidienne devient un workspace live plutôt qu’un déploiement immuable.

## Identité stable

- host : `host.tailnet.example` ;
- UI : `svc:oss` / `https://host.tailnet.example/` ;
- bridge Aster : `svc:oss-ops` / `https://host.tailnet.example/` ;
- environnement : `personal` ;
- UI loopback : `127.0.0.1:3010` ;
- PocketBase loopback : `127.0.0.1:8090` ;
- bridge loopback : `127.0.0.1:8788`.

## Layout

| Chemin | Responsabilité | Backup |
|---|---|---:|
| `/opt/daisy-apps/oss/mirror` | miroir Mutagen reconstructible, jamais édité | non |
| `/opt/daisy-apps/oss/mirror/node_modules` | dépendances distantes exclues de Mutagen | non |
| `/opt/daisy-apps/oss/cache` | caches npm/Vite reconstructibles | non |
| `/opt/daisy-apps/oss/runtime` | home et binaires épinglés | non |
| `/opt/daisy-apps/oss/data/pb_data` | SQLite/PocketBase durable | oui |
| `/opt/daisy-apps/oss/data/aster` | artefacts collectés depuis Aster | oui |
| `/opt/daisy-apps/oss/.env` | secrets runtime hors Git | secret, pas Mutagen |

Le checkout local `~/code/oss-observatory` et Git sont les seules sources éditables. Mutagen réplique en `one-way-replica`. Les commits et pushes restent explicites.

## Runtime

`oss-live.service` exécute Process Compose sans serveur API. Process Compose supervise :

1. PocketBase stable, avec `--automigrate=false` ;
2. Vite en loopback avec HMR WSS via l’URL canonique ;
3. le bridge Node Aster sous `node --watch`.

Les sauvegardes, migrations, imports et transformations de données ne sont jamais déclenchés par une sauvegarde de code. Le worker long et le timer hebdomadaire restent sur Aster ; seul le bridge de contrôle/collecte vit sur Cosmos.

## Activation séquencée

Chaque commande mutative exige une approbation séparée :

```bash
just oss-live-prepare apply   # prérequis et chemins, sans cutover
just oss-sync-apply apply     # session Mutagen + LaunchAgent
just host-apply cosmos apply  # runtime et cutover, après snapshot validé
```

Tailscale et Notion restent deux opérations ultérieures distinctes. Le runtime immuable historique sous `/opt/daisy-apps/oss/app` et `release.conf` est conservé comme rollback jusqu’à validation finale.

## Opérations

```bash
just oss-sync-status
just oss-sync-flush
just oss-live-status
just oss-live-logs
just oss-live-check
just oss-live-smoke
```

## Backup et rollback

- source Restic : `/opt/daisy-apps/oss/data` ;
- repository : `rclone:gdrive_capsule:oss` ;
- timer : `oss-restic-backup.timer` ;
- restore : `backup/README.md`.

Avant le cutover, capturer un snapshot PocketBase cohérent et checksummé. Pour revenir au runtime précédent : arrêter/désactiver `oss-live.service`, réactiver `oss.service` et `oss-ops.service`, puis vérifier les trois endpoints. Aucun rollback ne doit remplacer ou synchroniser la base SQLite via Mutagen.

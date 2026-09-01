# oss-sync

Profil déclaratif du miroir Mutagen partagé entre le checkout autoritatif OSS Observatory sur Marigold et Cosmos :

```text
~/code/oss-observatory
  -> root@cosmos:/opt/daisy-apps/oss/mirror
```

## Contrat

- profil : `live-mirror.json` ;
- moteur : `ops/mutagen/live-mirror/` ;
- session : `oss-observatory-cosmos` ;
- mode : `one-way-replica` ;
- state directory : `~/.local/state/live-mirror/oss-sync` ;
- logs : `~/.local/log/live-mirror/oss-sync` ;
- LaunchAgent : `com.jeremiealcaraz.oss-sync` ;
- beta : `/opt/daisy-apps/oss/mirror`, owner/group `oss` ;
- marker : `.OSS_MUTAGEN_MIRROR`, root-owned mode `0444`.

Le checkout Marigold et Git restent les seules sources éditables. Cosmos conserve une dernière réplique utilisable lorsque le contrôleur est hors ligne. Le miroir ne committe et ne pousse jamais.

## Exclusions et données

Le socle partagé exclut VCS, `.env*`, secrets, dépendances, caches, logs, sorties de build, `/data`, `var`, bases SQLite et tout `pb_data`. Les données PocketBase et les artefacts Aster restent sous `/opt/daisy-apps/oss/data`, en dehors de la beta et sous le contrat Restic existant.

## Commandes

```bash
just oss-sync-validate
just oss-sync-apply          # dry-run par défaut
just oss-sync-test
just oss-sync-start
just oss-sync-status
just oss-sync-monitor
just oss-sync-flush
just oss-sync-pause
just oss-sync-resume
just oss-sync-smoke
just oss-sync-check
just oss-sync-stop
just oss-sync-launchd-check
```

Les commandes mutatives de création ou remplacement de session exigent une approbation runtime dédiée. `stop` est un alias non destructif de pause. Aucun reset ou terminate normal n’est exposé.

## Migration et rollback

Le contrôleur historique introduit par le commit `40d3a629` utilisait `~/.local/state/oss-sync`. Son code reste récupérable depuis Git et son state directory ne doit pas être supprimé pendant la certification. Le nouveau daemon utilise un répertoire différent, ce qui empêche les doubles contrôleurs.

Avant activation, vérifier que l’ancien LaunchAgent et l’ancienne session sont absents ou pausés. En cas d’échec avant cutover runtime, pauser le nouveau contrôleur et restaurer le contrôleur historique depuis `40d3a629` après approbation explicite. Ce rollback ne touche ni Process Compose, ni `/opt/daisy-apps/oss/data`, ni Tailscale, ni Notion.

# oss-sync

Miroir Mutagen infra-owned du checkout autoritatif de Marigold vers Cosmos :

```text
~/code/oss-observatory
  -> root@host.tailnet.example.:/opt/daisy-apps/oss/mirror
```

## Contrat

- session : `oss-observatory-cosmos` ;
- mode : `one-way-replica` ;
- controller : Marigold ;
- source de vérité : checkout Marigold + Git ;
- beta : miroir runtime reconstructible sur Cosmos ;
- auto-start : LaunchAgent `com.jeremiealcaraz.oss-sync` ;
- Mutagen 0.18.1 épinglé, archive officielle Darwin arm64 vérifiée par SHA-256 ;
- `MUTAGEN_DATA_DIRECTORY` isolé sous `~/.local/state/oss-sync/mutagen`.

Les wrappers OpenSSH imposent `StrictHostKeyChecking=yes`. Le `known_hosts` dédié est généré depuis les clés SSH authentifiées par le control plane Tailscale. Aucun TOFU, scan brut ou accès public n’est autorisé.

## Ordre d’activation

Chaque étape requiert son approbation explicite :

1. `just oss-live-prepare apply` prépare uniquement l’utilisateur, les runtimes et les chemins vides sur Cosmos ;
2. `just oss-sync-apply apply` installe/crée la session et le LaunchAgent ;
3. le snapshot PocketBase cohérent est validé séparément ;
4. `just host-apply cosmos apply` effectue le cutover runtime ;
5. Tailscale puis Notion sont validés ou modifiés dans des opérations distinctes.

## Commandes normales

```bash
just oss-sync-apply          # dry-run
just oss-sync-start
just oss-sync-status
just oss-sync-monitor
just oss-sync-flush
just oss-sync-pause
just oss-sync-resume
just oss-sync-smoke
just oss-sync-check
just oss-sync-stop           # pause sans suppression
```

Les commandes destructives `reset` et `terminate` sont volontairement absentes. Une recréation future exige une analyse de suppression beta et une approbation dédiée.

## Exclusions

Le miroir exclut `.git`, `.env*`, `_secrets`, `secrets`, `.bin`, `node_modules`, `dist`, `var`, `pb_data`, logs, caches, sorties de build et credentials usuels. Les dépendances et caches distants restent disponibles hors synchronisation. Les données PocketBase et artefacts Aster restent sous `/opt/daisy-apps/oss/data`, hors racine miroir.

Le marqueur `.OSS_MUTAGEN_MIRROR` est installé root-owned, groupe `oss`, mode `0444`. Le smoke borné vérifie create/update/delete, exclusions et écrasement d’une écriture beta sans altérer l’alpha.

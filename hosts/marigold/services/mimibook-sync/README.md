# mimibook-sync

Miroir Mutagen infra-owned du checkout autoritatif de Marigold vers Buttercup :

```text
~/code/mimibook
  -> root@host.tailnet.example.:/srv/mimibook/repo
```

## Contrat

- session : `mimibook-buttercup` ;
- mode : `one-way-replica` ;
- profil : `live-mirror.json` ;
- moteur partagé : `ops/mutagen/live-mirror/` sur Marigold ;
- source de vérité : checkout Marigold + Git ;
- beta : miroir runtime reconstructible sur Buttercup ;
- auto-start : LaunchAgent `com.jeremiealcaraz.mimibook-sync` ;
- Mutagen 0.18.1 épinglé, archive officielle Darwin arm64 vérifiée par SHA-256 ;
- nouvel état isolé sous `~/.local/state/live-mirror/mimibook-sync` ;
- état historique préservé sous `~/.local/state/mimibook-sync` pour rollback.

La migration utilise `compatibility.strategy: replace` : les exclusions communes ajoutent des frontières que la session Mutagen existante ne peut pas modifier en place. L’ancienne session reste donc pausée et intacte ; aucune commande `terminate` ou `reset` n’est utilisée.

Les wrappers OpenSSH imposent `StrictHostKeyChecking=yes`. Le `known_hosts` dédié est généré depuis les clés SSH authentifiées par le control plane Tailscale. Aucun TOFU, scan brut ou accès public n’est autorisé.

## Ordre d’activation

Chaque étape requiert son approbation explicite :

1. `just mimibook-live-prepare apply` crée uniquement l’utilisateur `mimibook` et les chemins vides sur Buttercup ;
2. la migration pause le contrôleur historique, puis `LIVE_MIRROR_LEGACY_CONTROLLER_STOPPED=1 just mimibook-sync-apply apply` crée la session partagée et reprend le même LaunchAgent ;
3. `just mimibook-sync-smoke` valide l’autorité, les exclusions et la persistance des caches beta ;
4. `just host-apply buttercup apply` converge ensuite le runtime live de l’issue infra#737 ;
5. Tailscale, Notion et backup restent des opérations séparées.

## Commandes normales

```bash
just mimibook-sync-validate
just mimibook-sync-apply          # dry-run
just mimibook-sync-start
just mimibook-sync-status
just mimibook-sync-monitor
just mimibook-sync-flush
just mimibook-sync-pause
just mimibook-sync-resume
just mimibook-sync-smoke
just mimibook-sync-check
just mimibook-sync-stop           # pause sans suppression
```

Les commandes destructives `reset` et `terminate` sont volontairement absentes. Une recréation future exige une analyse de suppression beta et une approbation dédiée.

## Exclusions

Le miroir exclut VCS, secrets et credentials, `node_modules`, environnements Python, caches, logs, SQLite et sorties générées (`build`, `target`, `dist`, PDF Review public, bundles Book Cover). Les chemins ignorés restent disponibles côté beta afin que Buttercup conserve ses dépendances et ses builds entre deux synchronisations.

Review Core reste sous `/var/lib/mimibook`, hors racine miroir. Les caches distants appartiennent à `/var/cache/mimibook` ou aux chemins ignorés du miroir.

Le marqueur `.MIMIBOOK_MUTAGEN_MIRROR` est installé root-owned, groupe `mimibook`, mode `0444`. Le smoke borné vérifie create/update/delete, exclusions, conservation d’un cache beta et écrasement d’une écriture beta sans altérer l’alpha.

## Validation live #749

La bascule a pausé le LaunchAgent et la session historiques avant de créer l’état partagé. Une seule session partagée est active. Les smokes create/update/delete, exclusions et écrasement beta, puis pause/reprise, reconnexion et LaunchAgent ont réussi. L’ancien état reste intact pour rollback ; le contrôleur historique est récupérable au commit `3d6dcf7d`.

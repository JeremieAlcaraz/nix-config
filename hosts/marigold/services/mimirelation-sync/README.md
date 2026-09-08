# mimirelation-sync

Profil déclaratif du miroir Mutagen partagé entre le checkout autoritatif MimiRelation sur Marigold et le runtime Jasmine :

```text
~/code/mimirelation
  -> root@jasmine:/srv/mimirelation/repo
```

## Contrat

- profil : `live-mirror.json` ;
- moteur : `ops/mutagen/live-mirror/` ;
- session : `mimirelation-jasmine` ;
- mode : `one-way-replica` ;
- state directory : `~/.local/state/live-mirror/mimirelation-sync` ;
- logs : `~/.local/log/live-mirror/mimirelation-sync` ;
- LaunchAgent : `com.jeremiealcaraz.live-mirror.mimirelation-sync` ;
- beta : `/srv/mimirelation/repo`, owner/group `mimirelation` ;
- marker : `.MIMIRELATION_MUTAGEN_MIRROR`, root-owned mode `0444`.

Marigold et Git restent les seules autorités éditables. Jasmine conserve une réplique runtime reconstructible et ne devient jamais un checkout Git. Le contrôleur ne committe et ne pousse rien.

## Exclusions

Le socle partagé exclut VCS, `.env*`, secrets, dépendances, caches, logs, `var`, `.bin`, `dist`, bases SQLite, tout `pb_data` et uniquement le répertoire `/data` à la racine du miroir. Le répertoire suivi `src/data` reste donc du code synchronisé sans réinclure de donnée durable. Le profil ajoute les sorties locales de l’extension :

- `extension/.output` ;
- `extension/.wxt` ;
- `extension/test-results` ;
- `extension/playwright-report`.

`pb_migrations` reste synchronisé : il appartient au code, mais aucune migration n’est exécutée par le miroir.

Les données réelles `/var/lib/mimirelation/pb_data` sont hors de la beta et hors scope de #735.

## Commandes

```bash
just mimirelation-sync-validate
just mimirelation-sync-apply          # dry-run par défaut
just mimirelation-sync-test
just mimirelation-sync-status
just mimirelation-sync-monitor
just mimirelation-sync-flush
just mimirelation-sync-pause
just mimirelation-sync-resume
just mimirelation-sync-smoke
just mimirelation-sync-check
just mimirelation-sync-stop
just mimirelation-sync-launchd-check
```

Toute reconstruction par `just mimirelation-sync-apply apply` reste soumise à une approbation runtime explicite.

Commandes d’exploitation : `start`, `status`, `monitor`, `flush`, `pause`, `resume` et `stop`. `stop` est un alias de pause. Aucune commande normale `terminate` ou `reset` n’est exposée.

## Validation live #735

L’activation a validé une unique session active, create/update/delete, exclusions, écrasement beta, pause/reprise/flush, reconnexion LaunchAgent et disponibilité de la dernière réplique pendant une pause du contrôleur. Le marker est `root:mimirelation:444`, `pb_migrations` est répliqué et `/var/lib/mimirelation/pb_data` reste extérieur et intact.

Le runtime Process Compose (#732), les données/backup (#733) et la publication Tailscale (#734) restent séparés.

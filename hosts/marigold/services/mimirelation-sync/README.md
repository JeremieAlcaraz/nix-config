# mimirelation-sync

Profil déclaratif du miroir Mutagen partagé entre le checkout autoritatif MimiRelation sur Marigold et le runtime Jasmine :

```text
~/code/relation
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

Le socle partagé exclut VCS, `.env*`, secrets, dépendances, caches, logs, `var`, `.bin`, `dist`, bases SQLite et tout `pb_data`. Le profil ajoute les sorties locales de l’extension :

- `extension/.output` ;
- `extension/.wxt` ;
- `extension/test-results` ;
- `extension/playwright-report`.

`pb_migrations` reste synchronisé : il appartient au code, mais aucune migration n’est exécutée par le miroir.

Les données réelles `/var/lib/mimirelation/pb_data` sont hors de la beta et hors scope de #735.

## Commandes repository-only

```bash
just mimirelation-sync-validate
just mimirelation-sync-apply
just mimirelation-sync-launchd-check
just mimirelation-sync-test
```

`apply` utilise `dry-run` par défaut. Aucun SSH, Tailscale, Mutagen, LaunchAgent ou fichier distant n’est modifié pendant cette phase.

## Commandes runtime

Après commit/push, vérification de Jasmine et approbation explicite :

```bash
just mimirelation-sync-apply apply
just mimirelation-sync-smoke
just mimirelation-sync-check
```

Commandes d’exploitation : `start`, `status`, `monitor`, `flush`, `pause`, `resume` et `stop`. `stop` est un alias de pause. Aucune commande normale `terminate` ou `reset` n’est exposée.

Le runtime Process Compose (#732), les données/backup (#733) et la publication Tailscale (#734) restent séparés.

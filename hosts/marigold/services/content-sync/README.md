# content-sync

> **#800 : migration en préparation, pas encore activée.** L'ancien alpha
> `~/code/j12zcontent` est un placeholder et les sessions historiques sont pausées.
> Le candidat `mimicontent-live-mirror.json` utilise `~/code/mimicontent` et un état
> distinct. Voir [les exclusions, preuves et gates de démarrage](RECONCILIATION-800.md).
> Ne pas lancer le rollback historique ci-dessous : il reprendrait l'alpha disparu.

Profil Mutagen code-only de J12Z Content vers Bluebell :

```text
~/code/j12zcontent
  -> root@bluebell:/srv/j12zcontent/repo
```

La session est une réplique `one-way-replica` et ignore explicitement `/content`. Elle transporte le code KiwiFS et les sources UI pour Air/Vite, jamais le workspace éditorial durable `/var/lib/content/repo`.

## Profil actif

- moteur : `ops/mutagen/live-mirror/` ;
- profil : `live-mirror.json` ;
- session : `j12z-content-code-bluebell` ;
- state : `~/.local/state/live-mirror/content-code-sync` ;
- LaunchAgent : `com.j12z.content-code-sync` ;
- destination : `/srv/j12zcontent/repo` ;
- ownership Beta : `contentdev:contentdev` ;
- ignores spécifiques : `/content`, `/exports` et état KiwiFS.

Les ignores Mutagen sont verrouillés lors de la création. Le passage depuis l’ancienne session nécessite le flux de migration explicite ; un simple restart ne suffit pas.

## Migration réversible

`legacy-live-mirror.json` préserve exactement la déclaration de la session précédente `j12z-content-bluebell`. `migrate.sh` crée une nouvelle session dans un state directory distinct : aucune commande `terminate`, `reset` ou suppression n’est utilisée.

```bash
just content-sync-migrate                         # dry-run
# après approbation exacte
just content-sync-migrate apply content-code-only
```

Le contrôleur retire d’abord l’ancien LaunchAgent et pause l’ancienne session, démarre la session code-only, puis exécute smoke et check. En cas d’échec, le trap reprend la déclaration historique.

Rollback explicite :

```bash
just content-sync-migrate rollback restore-legacy
```

Les deux state directories et le contenu Beta sont conservés. Comme Mutagen ne scanne, ne propage et ne supprime pas un chemin ignoré, `/srv/j12zcontent/repo/content` reste une copie de rollback read-only après activation du profil code-only.

## Exploitation

```bash
just content-sync-start
just content-sync-status
just content-sync-monitor
just content-sync-flush
just content-sync-pause
just content-sync-resume
just content-sync-smoke
just content-sync-check
just content-sync-launchd-check
```

Le marker `.CONTENT_MUTAGEN_MIRROR` reste root-owned, groupe `contentdev`, mode `0444`. Les wrappers SSH gardent `StrictHostKeyChecking=yes` avec les host keys authentifiées par Tailscale.

## Frontières

- aucune synchronisation bidirectionnelle ;
- aucune écriture depuis Bluebell vers Marigold ;
- aucun contenu Git durable dans Mutagen ;
- aucun secret dans le profil ou le plist ;
- aucune recréation implicite d’une session existante ;
- aucune suppression de l’état historique sans approbation séparée.

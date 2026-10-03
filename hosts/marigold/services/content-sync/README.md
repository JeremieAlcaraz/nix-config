# content-sync

> **#800 appliquée et vérifiée.** Le profil actif utilise `~/code/mimicontent`.
> Les sessions historiques pointant vers le placeholder `~/code/j12zcontent` restent
> pausées et ne constituent plus un rollback exécutable. Voir
> [les exclusions, preuves et procédure de récupération](RECONCILIATION-800.md).

Profil Mutagen code-only de MimiContent vers Bluebell :

```text
~/code/mimicontent
  -> root@bluebell:/srv/j12zcontent/repo
```

La session est une réplique `one-way-replica`. Elle transporte le code KiwiFS et
les sources nécessaires à Air/Vite, jamais le workspace éditorial durable
`/var/lib/content/repo`. Les artefacts, dépendances et caches générés sur
Bluebell restent ignorés et préservés.

## Profil actif

- moteur : `ops/mutagen/live-mirror/` ;
- profil : `mimicontent-live-mirror.json` ;
- session : `mimicontent-code-bluebell` ;
- state : `~/.local/state/live-mirror/mimicontent-code-sync` ;
- LaunchAgent : `com.j12z.mimicontent-code-sync` ;
- destination : `/srv/j12zcontent/repo` ;
- ownership Beta : `contentdev:contentdev` ;
- ignores spécifiques documentés dans `RECONCILIATION-800.md`.

Les ignores Mutagen sont verrouillés lors de la création. Toute évolution exige
une nouvelle répétition isolée et une nouvelle session ; un restart ne suffit pas.

## Historique et récupération

`live-mirror.json`, `legacy-live-mirror.json` et
[`legacy/content-dev-sync/`](./legacy/content-dev-sync/) conservent les
déclarations des sessions historiques, toutes pausées. Cette archive imbriquée
n’est pas un second workload et n’expose aucune recette normale de démarrage ou
de reprise. `migrate.sh` est lui aussi historique :
**ne pas l'appliquer et ne pas exécuter son rollback**, car ces profils ciblent
l'alpha disparu `~/code/j12zcontent`.

Le rollback sûr de #800 consiste à pauser le profil actif, diagnostiquer, puis
restaurer explicitement depuis la sauvegarde vérifiée décrite dans
`RECONCILIATION-800.md` après approbation. Il ne reprend jamais un ancien writer.
Les états historiques et la Beta ont été conservés sans `terminate` ni `reset`.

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

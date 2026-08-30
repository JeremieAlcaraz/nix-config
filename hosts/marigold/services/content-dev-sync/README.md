# content-dev-sync

Profil déclaratif du miroir Mutagen partagé entre le checkout autoritatif de Marigold et le runtime Bluebell :

```text
~/code/j12zcontent
  -> root@bluebell:/srv/j12zcontent/repo
```

## Contrat actif

- profil : `live-mirror.json` ;
- moteur : `ops/mutagen/live-mirror/` ;
- session : `j12z-content-bluebell` ;
- mode : `one-way-replica` ;
- state directory : `~/.local/state/live-mirror/content-dev-sync` ;
- LaunchAgent : `com.j12z.content-dev-sync` ;
- version : Mutagen `0.18.1` épinglé et vérifié par checksum ;
- source de vérité : Marigold + Git ;
- beta : miroir runtime Bluebell reconstructible.

Le moteur utilise `--no-global-configuration`, un daemon isolé et les wrappers OpenSSH partagés. Le `known_hosts` propre au profil est régénéré atomiquement en mode `0600` depuis les `sshHostKeys` de la réponse Tailscale authentifiée. Aucun TOFU, `ssh-keyscan` ou `StrictHostKeyChecking=no` n’est autorisé.

Le marker `.CONTENT_DEV_MUTAGEN_MIRROR` reste root-owned, groupe `contentdev`, mode `0444`. Les fichiers synchronisés utilisent l’utilisateur et le groupe `contentdev`.

## Commandes

```bash
just content-dev-sync-apply          # dry-run par défaut
just content-dev-sync-start
just content-dev-sync-status
just content-dev-sync-monitor
just content-dev-sync-flush
just content-dev-sync-pause
just content-dev-sync-resume
just content-dev-sync-smoke
just content-dev-sync-check
just content-dev-sync-stop
just content-dev-sync-launchd-check
```

`stop` pause la session sans la supprimer. Le moteur partagé n’expose aucune commande normale `terminate` ou `reset` et n’automatise jamais Git.

## Exclusions

Le profil ajoute le marker, `/exports` et `.kiwi/state` aux exclusions communes obligatoires. Le socle partagé protège VCS, secrets, fichiers d’environnement, dépendances, caches, logs et données applicatives. Une exclusion de profil ne peut pas annuler ce socle.

Les ignores étant verrouillés lors de la création d’une session Mutagen, la migration #748 a utilisé un nouveau state directory plutôt que de réinitialiser la session historique.

## Rollback conservé

L’état historique reste intact et pausé sous `~/.local/state/content-dev-sync`. Il contient deux anciennes sessions de même nom découvertes pendant le préflight. Aucun state directory ni session historique ne doit être supprimé sans approbation séparée.

Le contrôleur historique reste récupérable dans Git au commit `a9934935`. En cas de rollback exceptionnel, suivre `docs/live-mirrors/MIGRATION.md` et ne jamais activer simultanément les anciens et nouveaux contrôleurs.

## Validation du canari

La bascule #748 a validé :

- comparaison alpha/beta sans différence ni suppression beta-only ;
- create/update/delete ;
- exclusions sensibles ;
- écrasement d’une modification beta ;
- pause, reprise, flush et reconnexion LaunchAgent ;
- marker `root:contentdev:444` ;
- un seul contrôleur partagé actif ;
- anciennes sessions conservées et pausées pour rollback.

Air, Vite, Azalea et les données applicatives n’ont pas été modifiés.

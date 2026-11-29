# Primrose — workspace cal-worker

Le dépôt Gitea `jeremiealcaraz/cal-worker` reste la source de vérité. Le checkout de développement est `/srv/cal-worker-dev/cal-worker`. Il ne sert pas de répertoire de travail à `cal-worker.service`, qui conserve `/var/lib/cal-worker` et `/usr/local/bin/cal-worker`.

Le workspace et ses prérequis sont déclarés dans `../../capabilities.yaml`. L'agent de développement utilise le Pi global de l'infra, avec un profil et des sessions distincts dans `/srv/cal-worker-dev`. Les ressources métier du projet peuvent vivre dans `.pi/` dans le checkout ; aucun secret n'y est stocké. Git utilise une clé de dépôt dédiée ; le profil API utilise le Bot commun `gitea-workspace` (item `Personal/gitea-workspace`). Ne pas réutiliser le token Calendar, Drive ou Clover du service.

## Accès depuis Marigold

```sh
ssh -t -o ForwardAgent=no root@primrose /usr/local/bin/tuios attach cal-worker
```

Depuis le dépôt infra, l'équivalent est `just workspace attach primrose cal-worker`. La session `cal-worker` ouvre le checkout et dispose d'une fenêtre Pi dédiée. La fermeture du client SSH conserve la session.

## Fournisseur Pi de développement — Clover

`models.json` est la déclaration non secrète à installer dans `/srv/cal-worker-dev/profile/models.json`. Le profil sélectionne `clover/gpt-6.1-terra` par défaut. Pi résout la clé au moment de la requête depuis un fichier `0600` stocké hors du workspace, dans `/etc/infra/workspaces/cal-worker/clover.key` (source `op://agents/clover-api-key/credential`). La reconstitution injecte cette clé séparément selon le parcours 1Password approuvé ; elle ne restaure pas une copie provenant du workspace. L'appel de recette est fictif, sans historique ni outils. Aucun identifiant Clover n'est ajouté au compte systemd `cal-worker`.

## Reconstruction

- Restaurer la clé Git et le mot de passe Restic depuis le manifeste SOPS `../../secrets/cal-worker-dev.yaml`. Vérifier la clé d'hôte Gitea par une source de confiance. Injecter séparément le jeton commun depuis 1Password. Le rôle du bot et la deploy key sont des permissions du dépôt Gitea, pas des secrets de production.
- Préparer Git, Restic et le Pi global, puis examiner `just workspace plan primrose cal-worker` avant application. Vérifier ensuite `just workspace access-check primrose cal-worker` ; cette lecture ne prouve pas les écritures.
- Installer TUIOS depuis le pin unique avec `just tuios install primrose` (puis `just tuios check primrose`), et Starship avec `ssh root@primrose 'bash -s' < hosts/primrose/services/cal-worker-dev/install-tools.sh`. Configurer le profil via `just dev-shell primrose apply` et `just dev-shell primrose check`, selon le [contrat commun](../../../../ops/dev-shell/README.md).
- Examiner `just workspace terminal-plan primrose cal-worker`, puis lancer `just workspace terminal-start primrose cal-worker`. Pour sauvegarder et vérifier une restauration isolée, suivre [le contrat de backup](workspace-backup.md).

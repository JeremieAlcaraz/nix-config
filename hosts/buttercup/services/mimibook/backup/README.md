# Sauvegarde et restauration Mimibook

La sauvegarde Restic chiffrée préserve l’état Review Core et, lorsqu’il est installé, le système de propositions Git. Le miroir applicatif Mutagen reste reconstructible et exclu.

## Périmètre à préserver

- `/var/lib/mimibook/*.sqlite` : sessions et propositions Review Core ;
- `/var/lib/mimibook-workspaces` : identité, branche et état de publication des worktrees ;
- `/srv/mimibook/git` : objets et éventuel commit local en attente d’un retry de push ;
- `/srv/mimibook/workspaces` : changements non commités encore en review ;
- aucun miroir applicatif : `/srv/mimibook/repo` reste hors backup ;
- aucun credential : `/etc/mimibook/workspace-gitea.env` reste hors staging et doit être recréé depuis SOPS ;
- les préférences et brouillons Book Cover restent dans le navigateur.

Le staging porte `format: 2` et indique `workspace_system: true` lorsque les trois frontières workspace sont présentes. Le validateur reste compatible avec les anciens snapshots `format: 1` contenant uniquement SQLite.

## Contrat

- dépôt : `rclone:gdrive_capsule:mimibook` ;
- source Restic : staging atomique `/var/lib/mimibook-backup/source` ;
- rétention : 7 snapshots quotidiens et 4 hebdomadaires ;
- `mimibook.service` et `mimibook-workspace-controller.service` sont arrêtés pendant la copie cohérente puis redémarrés ;
- le secret Restic est SOPS dans `hosts/buttercup/secrets/buttercup.yaml`, jamais dans Git en clair ;
- Git/Gitea assure la durabilité des branches publiées, mais ne remplace pas le backup des changements non commités.

## Ordre de restauration attendu

1. provisionner Buttercup depuis `hosts/buttercup/inventory.yaml` ;
2. appliquer le runtime Mimibook et installer le contrôleur workspace depuis un bundle vérifié ;
3. arrêter `mimibook.service` et `mimibook-workspace-controller.service` ;
4. restaurer les SQLite sous `/var/lib/mimibook` ;
5. restaurer le dépôt bare et les worktrees sous `/srv/mimibook`, puis l’état contrôleur sous `/var/lib/mimibook-workspaces` ;
6. rétablir les propriétaires `mimibook-git:mimibook-workspaces` sans recopier de credential depuis le backup ;
7. installer de nouveau le credential depuis SOPS ;
8. démarrer le contrôleur puis Mimibook ;
9. lancer les checks workspace et host ;
10. comparer chaque worktree restauré avec sa proposition Review Core avant toute publication ou suppression.

`just buttercup-backup-setup dry-run`, `just buttercup-backup-setup apply buttercup` et `just buttercup-restore-smoke apply buttercup` séparent respectivement la planification, la convergence et la preuve de restauration. Le smoke restore restaure sous `/var/tmp`, ne remplace jamais les données live et doit valider les formats 1 et 2.

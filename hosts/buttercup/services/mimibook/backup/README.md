# Sauvegarde et restauration Mimibook

La sauvegarde Restic chiffrée préserve exclusivement l’état Review Core sous `/var/lib/mimibook`. Le dépôt Git `mimibook` reconstruit le code, les manuscrits et les assets déclaratifs.

## Périmètre à préserver

- `/var/lib/mimibook/*.sqlite` et fichiers SQLite associés (`-wal`, `-shm`) ;
- aucun miroir applicatif : `/srv/mimibook/repo` est reconstructible depuis Git via Mutagen et reste hors backup ;
- aucun secret applicatif à ce stade ;
- les préférences et brouillons Book Cover restent dans le navigateur et ne sont pas couverts par le host.

## Contrat

- dépôt : `rclone:gdrive_capsule:mimibook` ;
- source Restic : staging atomique `/var/lib/mimibook-backup/source` ;
- rétention : 7 snapshots quotidiens et 4 hebdomadaires ;
- le secret Restic est SOPS dans `hosts/buttercup/secrets/buttercup.yaml`, jamais dans Git en clair ;
- les brouillons et préférences Book Cover sont locaux au navigateur : ils sont explicitement hors périmètre du host.

## Ordre de restauration attendu

1. provisionner Buttercup depuis `hosts/buttercup/inventory.yaml` ;
2. appliquer le runtime Mimibook épinglé ;
3. arrêter `mimibook.service` ;
4. restaurer `/var/lib/mimibook` avec le propriétaire `mimibook:mimibook` et le mode `0750` ;
5. démarrer le service puis lancer `just host-check buttercup` ;
6. prouver une restauration réelle avant de déclarer la sauvegarde configurée.

`just buttercup-backup-setup dry-run`, `just buttercup-backup-setup apply buttercup` et `just buttercup-restore-smoke apply buttercup` séparent respectivement la planification, la convergence et la preuve de restauration. Le smoke restore restaure sous `/var/tmp`, ne remplace jamais `/var/lib/mimibook`, redémarre le service puis lance le host-check.

# Sauvegarde et restauration Mimibook

La sauvegarde est **requise mais pas encore configurée**. Le dépôt Git `mimibook` permet de reconstruire le code, les manuscrits et les assets déclaratifs. Le chemin `/var/lib/mimibook` contient l’état Review Core propre au host et doit être sauvegardé avant que l’inventaire puisse passer à `backup.configured: true`.

## Périmètre à préserver

- `/var/lib/mimibook/*.sqlite` et fichiers SQLite associés (`-wal`, `-shm`) ;
- aucun miroir applicatif : `/srv/mimibook/repo` est reconstructible depuis Git via Mutagen et reste hors backup ;
- aucun secret applicatif à ce stade ;
- les préférences et brouillons Book Cover restent dans le navigateur et ne sont pas couverts par le host.

## Ordre de restauration attendu

1. provisionner Buttercup depuis `hosts/buttercup/inventory.yaml` ;
2. appliquer le runtime Mimibook épinglé ;
3. arrêter `mimibook.service` ;
4. restaurer `/var/lib/mimibook` avec le propriétaire `mimibook:mimibook` et le mode `0750` ;
5. démarrer le service puis lancer `just host-check buttercup` ;
6. prouver une restauration réelle avant de déclarer la sauvegarde configurée.

Aucune commande de backup ou de restore n’est activée dans cette première déclaration. Une issue dédiée doit choisir la stratégie, ajouter sa configuration machine-readable et enregistrer une preuve de restauration.

# Backup Mimijob — contrat différé

Le backup de `/var/lib/mimijob` est obligatoire mais volontairement non configuré par infra #786.

Infra #790 devra définir le staging cohérent, les credentials Restic récupérables, la rétention, le timer et un restore isolé validé. Jusqu’à cette preuve :

- `spec.backup.configured` reste `false` ;
- aucun timer de backup n’est activé ;
- aucune publication canonique de Mimijob n’est autorisée ;
- le snapshot applicatif initial reste un artefact privé hors Git.

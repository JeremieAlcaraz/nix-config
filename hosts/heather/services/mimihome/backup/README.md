# Backup Mimihome — contrat en attente

## État

- backup requis : oui ;
- backup configuré : non ;
- source durable prévue : `/var/lib/mimihome/pocketbase` ;
- miroir `/srv/mimihome/repo` et caches `/var/cache/mimihome` : reconstructibles, exclus du backup ;
- issue propriétaire de l’implémentation et du restore isolé : infra #782.

## Garde-fous

Aucun transfert n’est autorisé par ce document. #782 devra arrêter le writer PocketBase, vérifier un snapshot source checksummé, restaurer dans le chemin durable, puis certifier un restore isolé avant de passer `backup.configured` à `true`.

Les credentials de backup et leurs copies de récupération devront rester dans 1Password comme source de vérité. Toute copie runtime sera hors Git, avec permissions strictes, et reproductible depuis 1Password.

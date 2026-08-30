# Backup et restauration MimiRelation

## État

Le backup est requis mais reste volontairement `configured: false` jusqu’à infra #733. Aucun timer, repository Restic, credential ou succès de restauration n’est inventé par la déclaration initiale de Jasmine.

## Donnée à protéger

Seul le contenu durable suivant doit entrer dans le backup applicatif :

```text
/var/lib/mimirelation/pb_data
```

Ne pas sauvegarder :

- `/srv/mimirelation/repo`, miroir Mutagen reconstructible ;
- `/var/cache/mimirelation`, cache reconstructible ;
- `/var/lib/mimirelation/runtime`, métadonnées runtime reconstructibles.

## Migration initiale

Relation #87 produit une archive PocketBase mode `0600`, son manifest et un sidecar SHA-256 après arrêt explicite du writer. Infra #733 vérifiera le checksum avant et après transfert, restaurera les données avec ownership `mimirelation:mimirelation`, validera SQLite et les collections, puis exécutera un smoke lecture/écriture.

## Certification future

Avant de passer `backup.configured` à `true`, infra #733 devra prouver :

1. un snapshot Restic réussi ;
2. un restore dans un répertoire temporaire isolé ;
3. les checks SQLite et PocketBase ;
4. l’absence de modification des données live ;
5. la documentation du rollback.

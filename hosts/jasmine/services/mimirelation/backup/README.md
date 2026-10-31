# Backup et restauration MimiRelation

## État

Le backup Restic applicatif chiffré protège les données durables PocketBase. Le premier snapshot et sa restauration isolée ont validé l’intégrité de l’archive, la préservation des données actives et la reprise du service.

Depuis infra#856 puis l’harmonisation #858, le [workspace Git et les sessions Pi](../../mimirelation-dev/harmonize/README.md)
ont leur sauvegarde séparée dans le même dépôt chiffré, sous le tag actif
`mimirelation-workspace` ; les snapshots historiques `jasmine-workspace` restent conservés. Le présent périmètre `mimirelation,pocketbase` reste inchangé ;
les filtres de rétention ne sélectionnent pas les snapshots du workspace.
Le helper de préparation utilise le `WorkingDirectory` effectif de systemd,
limité au miroir ou au checkout Git déclaré.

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

## Commandes

- `just jasmine-backup-setup dry-run` : plan sans mutation ;
- `just jasmine-backup-setup apply jasmine` : installe le secret et le timer sans lancer de backup ;
- `just jasmine-backup-now jasmine` : snapshot manuel explicitement confirmé ;
- `just jasmine-restore-smoke apply jasmine` : restauration isolée sous `/var/tmp`.

## Certification

Le passage à `backup.configured: true` repose sur les preuves suivantes :

1. un snapshot Restic réussi ;
2. un restore dans un répertoire temporaire isolé ;
3. les checks SQLite et PocketBase ;
4. l’absence de modification des données live ;
5. la documentation du rollback.

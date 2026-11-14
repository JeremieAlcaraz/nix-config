# Archive de restauration n8n — Whitelily

Whitelily est retirée de la flotte active. Ce document conserve uniquement le contrat d'archive nécessaire après son déprovisionnement.

## Dernière archive validée

| Élément | Valeur |
|---|---|
| Archive | `n8n_migration_20260720_000046.tar.gz` |
| Destination | dossier Google Drive `n8n` |
| Taille | 37 007 675 octets |
| Checksum | fichier compagnon `.sha256`, validation réussie le 2026-07-21 |
| Extraction | réussie le 2026-07-21 |
| Dump PostgreSQL | `n8n_database_backup.sql`, 4 755 671 octets |
| Import isolé | réussi le 2026-07-21 |
| Contrôle applicatif DB | 108 tables, 159 workflows, 143 exécutions |

La validation a utilisé un cluster PostgreSQL local temporaire. Aucun port, fichier ou schéma de production n'a été modifié.

## Données nécessaires à une restauration

Une restauration exige ensemble :

- le dump PostgreSQL ;
- l'archive des données `/var/lib/n8n` ;
- la clé `n8n/encryption_key` du manifest SOPS ;
- une version de n8n compatible avec le schéma sauvegardé.

L'archive contient aussi des fichiers de configuration sensibles. Elle doit rester privée et ne doit jamais être copiée dans Git, une issue ou des logs non protégés.

## Politique de conservation

Les archives Google Drive et `secrets/whitelily.yaml` sont conservées au minimum jusqu'au **2026-10-20**. À cette date, une décision explicite doit choisir entre :

1. purge définitive des archives et du manifest ;
2. conservation longue durée avec vérification périodique ;
3. migration vers un coffre d'archives dédié.

La suppression de la VM, du tunnel et des credentials d'exécution ne doit pas supprimer le dossier d'archives avant cette revue.

## Historique

Les anciennes commandes de timers et services Whitelily ont été retirées parce que la machine n'est plus déployable. Les preuves détaillées antérieures restent dans :

- `docs/history/rollouts/2026-07-19-restore-validation.md` ;
- `docs/reference/backups-inventory.md` ;
- l'historique Git de `hosts/whitelily/`.

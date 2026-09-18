# Backup chiffré et restore isolé de Mimijob

Issue : infra `#790`.

## Contrat

Jonquil préserve le répertoire PocketBase canonique dans un dépôt Restic chiffré dédié :

```text
rclone:gdrive_capsule:mimijob
```

La documentation PocketBase exige l’arrêt de l’application avant une copie manuelle transactionnellement sûre de `pb_data`. Le helper arrête donc tout `mimijob.service`, vérifie la disparition du writer, effectue un checkpoint WAL et `PRAGMA integrity_check`, construit un staging immuable et checksummé, puis redémarre et valide le runtime avant tout upload Restic.

Seul `/var/lib/mimijob/pocketbase` est sauvegardé. Le miroir `/srv/mimijob/repo`, les caches, dépendances, credentials, état Pi, rollback #789 et restores temporaires restent exclus.

## Layout

```text
live data       /var/lib/mimijob/pocketbase
staging         /var/lib/mimijob-backup/source
repository      rclone:gdrive_capsule:mimijob
restore smoke   /var/tmp/mimijob-restore-smoke.*
restore port    127.0.0.1:18092
```

## Schedule et rétention

- service : `mimijob-restic-backup.service` ;
- timer : `mimijob-restic-backup.timer` ;
- horaire : tous les jours à `04:40 UTC`, avec jusqu’à 10 minutes de jitter ;
- rétention : 7 snapshots quotidiens et 4 hebdomadaires ;
- Restic host : `jonquil` ;
- tags : `mimijob`, `pocketbase`, `daisy`.

Le timer est actif depuis la certification du premier backup, du `restic check --read-data-subset=100%` et du restore isolé du même snapshot.

## Credentials

La source de récupération durable est 1Password. Git ne contient ni valeur ni référence d’item. L’opérateur matérialise temporairement deux fichiers privés `0600`, sans afficher leur contenu :

- mot de passe du dépôt Restic Mimijob ;
- configuration rclone contenant le remote `[gdrive_capsule]`.

```bash
JONQUIL_RESTIC_PASSWORD_SOURCE=/private/0600/restic-password \
JONQUIL_RCLONE_CONFIG_SOURCE=/private/0600/rclone.conf \
  just mimijob-backup-setup apply MIMIJOB-BACKUP-JONQUIL
```

Destinations runtime : `/root/.config/restic/mimijob-password` et `/root/.config/rclone/rclone.conf`, mode `0600`. Le setup ne démarre aucun backup et n’active pas le timer.

## Phases review-first

Dry-runs :

```bash
just mimijob-backup-setup
just mimijob-restore-smoke
```

Mutations séparément approuvées :

```bash
just mimijob-backup-now MIMIJOB-BACKUP-NOW-JONQUIL
just mimijob-restore-smoke apply MIMIJOB-RESTORE-SMOKE-JONQUIL
just mimijob-backup-timer-activate MIMIJOB-BACKUP-TIMER-JONQUIL
just mimijob-backup-check
```

## Restore isolé

Le smoke sélectionne le dernier snapshot `jonquil`/`mimijob`, restaure sous un nouveau `/var/tmp/mimijob-restore-smoke.*`, vérifie chaque fichier, checksum et fait SQLite, puis démarre uniquement le PocketBase restauré sur `127.0.0.1:18092` avec un répertoire de migrations vide et `--automigrate=false`.

Il certifie que le PID systemd, l’inode de la base canonique et le listener `127.0.0.1:8092` restent inchangés. Le plaintext restauré est toujours supprimé par trap. Remplacer les données de production depuis Restic n’est volontairement pas automatisé et nécessiterait une future décision de maintenance séparée.

## Gate de certification

`spec.backup.configured` ne peut devenir `true` qu’après la réussite de toutes les preuves suivantes :

- staging cohérent après arrêt du writer ;
- premier snapshot chiffré ;
- lecture et vérification de 100 % des packs Restic ;
- dry-run de rétention ;
- restore isolé sain sur `127.0.0.1:18092` ;
- production inchangée ;
- aucun plaintext temporaire restant ;
- timer activé et contrôles finaux réussis.

Les changements repository-only n’autorisent aucune lecture de credential, installation, sauvegarde, restauration, activation de timer, mutation Tailscale, Proxmox ou Notion.

## Certification du 2026-09-18

- snapshot chiffré : `5d683c5e7dac` ;
- repository : `rclone:gdrive_capsule:mimijob` ;
- intégrité : 2 packs sur 2 lus, aucune erreur ;
- rétention : 7 daily / 4 weekly et dry-run validé ;
- restore : même snapshot sain sur `127.0.0.1:18092` ;
- production : PID et inode inchangés ;
- nettoyage : aucun listener isolé ou plaintext temporaire restant ;
- timer : actif et enabled, quotidien à `04:40 UTC` avec jusqu’à 10 minutes de jitter ;
- inventaire : `spec.backup.configured: true`.

## Sources officielles

- PocketBase, *Going to production — Backup and Restore* : arrêter l’application avant une copie manuelle transactionnellement sûre de `pb_data`.
- Restic 0.19.1, *Checking integrity and consistency* : `check` vérifie la structure ; `--read-data-subset` vérifie aussi les packs.
- Restic 0.19.1, *Removing snapshots according to a policy* : les politiques `--keep-daily`/`--keep-weekly` et `forget --dry-run` sont supportées.
- Restic 0.19.1, *Restoring from backup* : `restore <snapshot> --target <directory>` restaure vers une destination isolée.

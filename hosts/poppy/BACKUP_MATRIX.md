# Backup/Restore Matrix — poppy

> Poppy est retirée (`lifecycle: retired`). Cette matrice décrit l’ancien runtime ; elle ne décrit aucun timer actif et ses commandes ne doivent pas être relancées sur la production actuelle.

## Preuves historiques de restauration (avril 2026)

Issues de l’épopée #94 (mode Restic unique), dont le dossier de planification a été retiré :

- 2026-04-16, Twenty : backup forcé, canari dans `twenty_twenty-server-data`, restauration du snapshot `826afecd`, recopie des volumes et redémarrage ; canari supprimé et `twenty.service` actif.
- 2026-04-16, Vikunja : backup forcé, canari dans `/root/apps/vikunja/data`, restauration temporaire du snapshot `f30e5be4`, recopie complète et redémarrage ; canari supprimé et `vikunja.service` actif. Vikunja a ensuite été décommissionnée.
- Le snapshot `ee7783b7` a validé l’exécution manuelle de `twenty-restic-backup.service` après la migration vers les repos canoniques sans suffixe `-bak`.

## Référence rapide

| App | Service backup | Fréquence backup | Repo Drive (restic) | Prune | Commande restore recommandée |
|---|---|---|---|---|---|
| garage (S3) | `garage-restic-backup.service` (`garage-restic-backup.timer`) | `OnCalendar=*-*-* 01:20:00` (+ `RandomizedDelaySec=5m`) | `rclone:gdrive_capsule:garage` | via `restic-prune.timer` `03:30` quotidien + forget local du script garage | `just --justfile hosts/poppy/justfile restore-stack app=memos` (ou inspiration/twenty, garage-first) |
| memos | `memos-restic-backup.service` (`memos-restic-backup.timer`) | `OnCalendar=*-*-* 02:00:00` (+5m) | `rclone:gdrive_capsule:memos` | `restic-prune.timer` `03:30` quotidien | `just --justfile hosts/poppy/justfile restore-stack app=memos` |
| inspiration (canonique) | `inspiration-restic-backup.service` (`inspiration-restic-backup.timer`) | `OnCalendar=*-*-* 02:50:00` (+5m) | `rclone:gdrive_capsule:inspiration` | `restic-prune.timer` `03:30` quotidien + forget local du script inspiration | `just --justfile hosts/poppy/justfile restore-stack app=inspiration` |
| twenty | `twenty-restic-backup.service` (`twenty-restic-backup.timer`) | `OnCalendar=*-*-* 01:40:00` (+5m) | `rclone:gdrive_capsule:twenty` | `restic-prune.timer` `03:30` quotidien | `just --justfile hosts/poppy/justfile restore-stack app=twenty` |
| imagia (canonique) | `imagia-restic-backup.service` (`imagia-restic-backup.timer`) | `OnCalendar=*-*-* 03:05:00` (+5m) | `rclone:gdrive_capsule:imagia` | `restic-prune.timer` `03:30` quotidien | `just --justfile hosts/poppy/justfile restore-stack app=imagia` ou `restore-latest-ai app=imagia` |
| brand (canonique) | `brand-restic-backup.service` (`brand-restic-backup.timer`) | `OnCalendar=*-*-* 03:15:00` (+5m) | `rclone:gdrive_capsule:brand` | `restic-prune.timer` `03:30` quotidien | `just --justfile hosts/poppy/justfile restore-stack app=brand` |
| dashboard (canonique) | `dashboard-restic-backup.service` (`dashboard-restic-backup.timer`) | `OnCalendar=*-*-* 03:20:00` (+5m) | `rclone:gdrive_capsule:dashboard` | `restic-prune.timer` `03:30` quotidien | `just --justfile hosts/poppy/justfile restore-stack app=dashboard` |
| oss (canonique) | `oss-restic-backup.service` (`oss-restic-backup.timer`) | `OnCalendar=*-*-* 03:25:00` (+5m) | `rclone:gdrive_capsule:oss` | `restic-prune.timer` `03:30` quotidien | `just --justfile hosts/poppy/justfile restore-stack app=oss` |

## Notes
- Dépendance S3/Garage : `memos`, `inspiration`, `twenty`, `brand` => restore **garage-first** recommandé. Pour Brand, les objets visuels vivent dans le bucket Garage `brand` et sont couverts par `garage-restic-backup.timer`; le repo Restic `brand` couvre PocketBase, `.local` et l’état runtime applicatif. OSS Observatory n'a pas de dépendance Garage à ce stade; le repo Restic `oss` couvre `/root/apps/oss/data`.
- `inspiration` est le runtime canonique (`/root/apps/inspiration`, `inspiration.service`) et son timer backup est actif. Les ressources legacy de l’ancien service ont été supprimées le 2026-06-01 après snapshot final `46537052`.
- `imagia` est le runtime canonique (`/root/apps/imagia`, `imagia.service`). Son timer backup est actif.
- `brand` est le runtime canonique (`/root/apps/brand`, `brand.service`). Son timer backup couvre l’état applicatif; restaurer Garage d’abord pour récupérer le bucket `brand`.
- `dashboard` est le runtime canonique Homarr/Dashboard (`/root/apps/dashboard`, `dashboard.service`). Son timer backup arrête brièvement le service pour capturer un `/root/apps/dashboard/appdata` cohérent (SQLite, Redis persistence, uploads/imports).
- `oss` est le runtime canonique OSS Observatory (`/root/apps/oss`, `oss.service`). Son timer backup arrête brièvement le service pour capturer un état PocketBase/SQLite cohérent.
- `restic-snapshots-metrics.timer` expose quotidiennement `restic_snapshots_count{repo="..."}` via Node Exporter textfile après le prune de `03:30`.
- Point d'entrée stratégie globale : `docs/reference/restore-strategy.md`.

## Validation non destructive

Depuis la racine du repo `infra` :

```bash
just --justfile hosts/poppy/justfile snapshots
```

Cette commande lit les repos Restic distants et peut rencontrer un rate-limit temporaire Google Drive/rclone. En cas de rate-limit, attendre puis relancer plus tard.

## Smoke restore complet

Commande disponible :

```bash
just --justfile hosts/poppy/justfile smoke-all
```

Ne pas lancer sans accord explicite : ce smoke crée des canaries, déclenche des backups, restaure les dernières snapshots et redémarre plusieurs services applicatifs.

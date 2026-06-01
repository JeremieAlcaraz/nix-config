# Backup/Restore Matrix — poppy

## Référence rapide

| App | Service backup | Fréquence backup | Repo Drive (restic) | Prune | Commande restore recommandée |
|---|---|---|---|---|---|
| garage (S3) | `garage-restic-backup.service` (`garage-restic-backup.timer`) | `OnCalendar=*-*-* 01:20:00` (+ `RandomizedDelaySec=5m`) | `rclone:gdrive_capsule:garage` | via `restic-prune.timer` `03:30` quotidien + forget local du script garage | `just --justfile hosts/poppy/justfile restore-stack app=memos` (ou moodboard/twenty, garage-first) |
| memos | `memos-restic-backup.service` (`memos-restic-backup.timer`) | `OnCalendar=*-*-* 02:00:00` (+5m) | `rclone:gdrive_capsule:memos` | `restic-prune.timer` `03:30` quotidien | `just --justfile hosts/poppy/justfile restore-stack app=memos` |
| vikunja | `vikunja-restic-backup.service` (`vikunja-restic-backup.timer`) | `OnCalendar=*-*-* 02:20:00` (+5m) | `rclone:gdrive_capsule:vikunja` | `restic-prune.timer` `03:30` quotidien | `just --justfile hosts/poppy/justfile restore-stack app=vikunja` |
| moodboard (legacy retired) | `moodboard-restic-backup.service` (`moodboard-restic-backup.timer`) disabled since 2026-06-01 | arrêté après snapshot final `46537052` | `rclone:gdrive_capsule:moodboard` conservé | pas de nouveau backup automatique; prune central conserve la rétention | restore uniquement si rollback exceptionnel |
| inspiration (canonique) | `inspiration-restic-backup.service` (`inspiration-restic-backup.timer`) | `OnCalendar=*-*-* 02:50:00` (+5m) | `rclone:gdrive_capsule:inspiration` | `restic-prune.timer` `03:30` quotidien + forget local du script inspiration | `just --justfile hosts/poppy/justfile restore-stack app=inspiration` |
| twenty | `twenty-restic-backup.service` (`twenty-restic-backup.timer`) | `OnCalendar=*-*-* 01:40:00` (+5m) | `rclone:gdrive_capsule:twenty` | `restic-prune.timer` `03:30` quotidien | `just --justfile hosts/poppy/justfile restore-stack app=twenty` |
| prompt-lib-img (legacy / rollback-only) | `prompt-lib-img-restic-backup.service` (`prompt-lib-img-restic-backup.timer`) | `OnCalendar=*-*-* 01:40:00` (+5m) | `rclone:gdrive_capsule:prompt-lib-img` | `restic-prune.timer` `03:30` quotidien + forget local du script prompt-lib-img | `just --justfile hosts/poppy/justfile restore-latest-ai app=prompt-lib-img` |
| imagia (canonique) | `imagia-restic-backup.service` (`imagia-restic-backup.timer`) | `OnCalendar=*-*-* 03:05:00` (+5m) | `rclone:gdrive_capsule:imagia` | `restic-prune.timer` `03:30` quotidien | `just --justfile hosts/poppy/justfile restore-stack app=imagia` ou `restore-latest-ai app=imagia` |

## Notes
- Dépendance S3/Garage : `memos`, `inspiration`, `twenty` => restore **garage-first** recommandé. `moodboard` est legacy retired; le restore n'est à faire qu'en rollback exceptionnel.
- `vikunja` peut être restauré sans Garage.
- `inspiration` est le runtime canonique (`/root/apps/inspiration`, `inspiration.service`) et son timer backup est actif. `moodboard.service` et `moodboard-restic-backup.timer` sont disabled/inactive depuis le 2026-06-01; données/bucket/repo legacy conservés.
- `imagia` est le runtime canonique (`/root/apps/imagia`, `imagia.service`). Son timer backup est actif.
- `prompt-lib-img` est conservé volontairement comme legacy / rollback-only (`/root/apps/prompt-lib-img`, `prompt-lib-img.service`, bucket et repo restic legacy). Son alias public Tailscale est retiré; ne pas désactiver son timer ni supprimer ses données sans issue dédiée.
- `restic-snapshots-metrics.timer` expose quotidiennement `restic_snapshots_count{repo="..."}` via Node Exporter textfile après le prune de `03:30`.
- Point d'entrée stratégie globale : `docs/backups/RESTORE-STRATEGY.md`.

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

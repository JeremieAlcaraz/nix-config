# Stratégie de sauvegarde, d’alerte et de restauration

Dernière mise à jour de fond : 2026-07-26.

> **Attention : document partiellement historique.** Les lignes et commandes Poppy décrivent l’ancien hébergement, et la commande d’archive Gitea ci-dessous concerne l’ancien pipeline. Pour une intervention, vérifier l’inventaire et le runbook du host actuel, puis utiliser la procédure canonique de chaque service. Les résultats datés ne prouvent pas l’état actuel des sauvegardes.

Validation runtime la plus récente : [`RESTORE-VALIDATION-2026-07-19.md`](../history/rollouts/2026-07-19-restore-validation.md). Elle couvre l'intégrité des composants ; les validations applicatives de bout en bout restent suivies dans #473 et #576–#580. Les anciennes lignes Poppy ci-dessous restent historiques et seront consolidées dans #474.

Ce document clôture la stratégie de l'epic #209 : réduire la rétention Google Drive à 7 jours, fiabiliser les prunes Restic, alerter automatiquement, puis rendre les restores critiques vérifiables.

## Principes

- Rétention Google Drive par défaut : **7 jours**.
- Rétention Restic Poppy : **7 snapshots quotidiens** par repo.
- Les alertes critiques passent par **email + Telegram**.
- Un rapport hebdomadaire est envoyé par `backup-weekly-report.timer` sur `myosotis`.
- Les restores destructifs ou avec downtime ne sont jamais lancés sans confirmation explicite.

## Couverture critique

| Host | Donnée critique | Backup | Restore recommandé | Validation non destructive |
|---|---|---|---|---|
| `dandelion` | Gitea PostgreSQL + `/var/lib/gitea` + manifeste | `gitea-restic-backup.timer` vers `rclone:gdrive:gitea-restic`; archive historique conservée pendant canary | `gitea-restic-restore-smoke` puis restauration contrôlée PostgreSQL/fichiers selon `GITEA-BACKUP-RESTORE.md` | snapshots lisibles, `restic check`, `pg_restore --list`, restore isolé |
| `mimosa` | SurrealDB `j12zdotcom` (`prod` / `j12z`) | export logique cohérent par `j12zdotcom-surrealdb-restic-backup.timer` vers `rclone:gdrive_crocus:mimosa-j12zdotcom-surrealdb` | restaurer le dernier `j12z-prod.surql`, puis l'importer avec `surreal import` dans une instance arrêtée ou neuve avant remise en service | `restic check` et `j12zdotcom-surrealdb-restic-restore-smoke` (import isolé en mémoire, sans toucher la production) |
| `whitelily` (retirée) | archive n8n DB + données | archive finale Google Drive + manifest SOPS conservé | restauration isolée uniquement | checksum, extraction et import DB validés le 2026-07-21 |
| `daisy/lotus` | Garage S3 | `garage-restic-backup.timer` | `just daisy-garage-restore apply` avant de restaurer les consommateurs S3 | snapshots Restic lisibles; `just daisy-garage-check` OK |
| `poppy` | Garage S3 | `garage-restic-backup.timer` | ancienne référence pré-migration | snapshots Restic lisibles |
| `poppy` | Memos | `memos-restic-backup.timer` | `just --justfile hosts/poppy/justfile restore-stack app=memos` | snapshots Restic lisibles |
| `poppy` | Inspiration runtime | `inspiration-restic-backup.timer` | `just --justfile hosts/poppy/justfile restore-stack app=inspiration` | snapshots Restic lisibles |
| `poppy` | Twenty | `twenty-restic-backup.timer` | `just --justfile hosts/poppy/justfile restore-stack app=twenty` | snapshots Restic lisibles |
| `poppy` | Imagia metadata | `imagia-restic-backup.timer` vers `rclone:gdrive_capsule:imagia` | `just --justfile hosts/poppy/justfile restore-stack app=imagia` ou `restore-latest-ai app=imagia` | snapshots Restic lisibles, restore testable vers `/tmp` |
| `poppy` | Brand PocketBase + `.local` | `brand-restic-backup.timer` vers `rclone:gdrive_capsule:brand`; assets dans bucket Garage `brand` couverts par `garage-restic-backup.timer` | `just --justfile hosts/poppy/justfile restore-stack app=brand` | snapshots Restic lisibles, restore Garage-first documenté |
| `poppy` | J12Z content media assets | bucket Garage `j12z-assets` couvert par `garage-restic-backup.timer` via `/root/apps/garage/data` | `just --justfile hosts/poppy/justfile restore-stack app=garage` | restore Garage-first; pas de repo Restic applicatif séparé |
| `daisy/lotus` | Pocket TTS model artifacts | bucket Garage `tts-models` couvert par `garage-restic-backup.timer` via `/opt/daisy-apps/garage/data` | restaurer Garage puis `tts` peut sync `models/` depuis `s3://tts-models` | validation S3 upload/list/download avec key `tts-models-app` |
| `poppy` | OSS Observatory PocketBase data | `oss-restic-backup.timer` vers `rclone:gdrive_capsule:oss` | `just --justfile hosts/poppy/justfile restore-stack app=oss` | snapshots Restic lisibles, restore de `/root/apps/oss/data` |

## Commandes de contrôle non destructives

### Gitea / dandelion

```bash
ssh dandelion 'systemctl status gitea-restic-backup.timer --no-pager'
ssh dandelion 'systemctl list-timers "gitea-restic-*" --all --no-pager'
ssh dandelion 'sudo journalctl -u gitea-restic-backup.service -n 100 --no-pager'
ssh dandelion 'sudo systemctl start gitea-restic-check.service'
ssh dandelion 'sudo gitea-restic-restore-smoke'
```

L'ancien pipeline `gitea-backup.timer` n'est plus actif sur le LXC canonique. Les archives de la VM de rollback restent hors du chemin d'exploitation courant.

### SurrealDB j12zdotcom / Mimosa

```bash
ssh mimosa 'systemctl status j12zdotcom-surrealdb-restic-backup.timer --no-pager'
ssh mimosa 'systemctl list-timers "j12zdotcom-surrealdb-restic-*" --all --no-pager'
ssh mimosa 'sudo journalctl -u j12zdotcom-surrealdb-restic-backup.service -n 100 --no-pager'
ssh mimosa 'sudo systemctl start j12zdotcom-surrealdb-restic-check.service'
ssh mimosa 'sudo j12zdotcom-surrealdb-restic-restore-smoke'
```

Le smoke test restaure le dernier export, l'importe dans une instance SurrealDB éphémère en mémoire sur `127.0.0.1:8099`, puis vérifie que des tables ont été recréées. Il ne modifie pas `/var/lib/j12zdotcom/data/surrealdb/j12z-prod.db`.

Une restauration réelle est destructive et doit être approuvée explicitement : arrêter `j12zdotcom-core.service` et `j12zdotcom-surrealdb.service`, préserver l'ancien répertoire de données, démarrer une instance SurrealDB neuve avec les mêmes namespace/database, importer `j12z-prod.surql`, puis redémarrer et vérifier l'application. Ne jamais importer directement dans la base de production active.

### Archive n8n / Whitelily retirée

Il n'existe plus de contrôle runtime Whitelily. La dernière archive et sa clé de chiffrement sont conservées selon `hosts/whitelily/BACKUP_RESTORE.md` jusqu'à la revue du 2026-10-20.

### Restic / Daisy

Les accès aux repos `gdrive_capsule:<app>` sont déployés depuis le secret SOPS `hosts/daisy/secrets/daisy.yaml`. Auditer sans exposer les tokens :

```bash
just daisy-restic-rclone all audit
```

En cas d'échec après rotation OAuth ou mise à jour rclone, restaurer la configuration précédente et revenir au paquet Debian avec :

```bash
just daisy-restic-rclone <ct-host> rollback
```

Le rollback restaure `/root/.config/rclone/rclone.conf.pre-daisy-oauth`, remet le binaire rclone préexistant ou supprime la version épinglée lorsqu'il n'y en avait pas, puis vérifie l'accès rclone et la lecture des snapshots Restic. Il ne restaure aucune donnée applicative.

### Restic / Poppy

Utiliser le flux déclaré depuis ce repo, pas de manipulation Tailscale ad-hoc sur `poppy`.

```bash
just --justfile hosts/poppy/justfile snapshots
```

La commande peut solliciter Google Drive et rencontrer temporairement un rate-limit rclone. Dans ce cas, attendre puis relancer repo par repo ou s'appuyer sur les alertes `backup-timer-stale` / `backup-service-failed`.

## Restores critiques

### Gitea

Guide complet : `docs/guides/gitea-backup-restore.md`. Pour la migration VM → LXC, appliquer en plus le contrat de fraîcheur et d'identité de `hosts/dandelion/migration/cutover-contract.json` (document de conception retiré, consultable avec `git show 5c6c55cc:docs/plans/GITEA-LXC-IDENTITY-CUTOVER.md`) : snapshot final après gel des écritures, restauration explicite du même ID, puis transfert d'identité.

Ancienne commande interactive pour les archives historiques de la VM de rollback ; ne pas l’utiliser pour restaurer le pipeline Restic canonique du LXC :

```bash
cd /tmp
git clone http://dandelion:3000/jeremiealcaraz/infra.git
cd infra
sudo nix-shell -p sops rclone fzf jq yq-go --run ./scripts/restore-gitea.sh
```

Cette restauration est destructive pour l'état Gitea courant : elle arrête Gitea, restaure PostgreSQL et les fichiers, puis redémarre.

### Poppy Restic

Guide rapide : `hosts/poppy/BACKUP_MATRIX.md` et `hosts/poppy/runbook.md`.

Restores recommandés :

```bash
just --justfile hosts/poppy/justfile restore-stack app=memos
just --justfile hosts/poppy/justfile restore-stack app=inspiration
just --justfile hosts/poppy/justfile restore-stack app=twenty
just --justfile hosts/poppy/justfile restore-stack app=imagia
just --justfile hosts/poppy/justfile restore-stack app=brand
just --justfile hosts/poppy/justfile restore-stack app=oss
just --justfile hosts/poppy/justfile restore-latest-ai app=imagia
```

Règle d'or : restaurer Garage avant `memos`, `inspiration`, `twenty`, `brand`, les médias `j12z-assets`, ou les artefacts de modèles `tts-models` si les objets S3 sont concernés. Pour Brand, le bucket Garage `brand` contient les assets; le repo Restic `brand` contient PocketBase, `.local` et l’état runtime applicatif. Pour les médias de contenu J12Z et les modèles Pocket TTS, les buckets Garage `j12z-assets` et `tts-models` sont restaurés avec le repo Garage global, sans repo Restic applicatif séparé. OSS Observatory n'a pas de dépendance Garage à ce stade; son repo Restic `oss` restaure `/root/apps/oss/data`.

Note migration : `inspiration` restaure vers `/root/apps/inspiration` et redémarre `inspiration.service`.


Smoke complet disponible mais avec downtime/restores réels sur les apps :

```bash
just --justfile hosts/poppy/justfile smoke-all
```

Ne lancer ce smoke qu'avec accord explicite : il crée des canaries, déclenche des backups, restaure les dernières snapshots et redémarre plusieurs services.

### Archive n8n retirée

La restauration de Whitelily n'est plus une opération de production. Le dernier dump a été importé dans un PostgreSQL local temporaire le 2026-07-21, sans réutiliser de port ni de données de production. Voir `hosts/whitelily/BACKUP_RESTORE.md`.

## Validation runtime

- `dandelion` : run `gitea-restic-backup.service` du 2026-07-24 terminé avec succès ; snapshot cohérent `87dcf13e` ; Gitea et PostgreSQL actifs après le run.
- `mimosa` : pipeline déployé et validé sur le dépôt Google Drive réel le 2026-07-26 ; snapshot cohérent `10ea30be` (export 2,23 MiB), `restic check --read-data-subset=10%` sans erreur, puis restore smoke réussi avec 25 définitions de tables et 25 tables importées dans une instance SurrealDB en mémoire. Les services SurrealDB, Core et Web sont restés actifs.
- `whitelily` : retirée le 2026-07-21 ; archive finale validée et conservée jusqu’à la revue du 2026-10-20.
- `myosotis` : alertes backup en état normal et rapport hebdomadaire envoyé par email + Telegram.

## Suivi restant

- #226 : ajouter une alerte timer missing et exposer `restic_snapshots_count` pour une vérification quantitative fine des snapshots Restic.
- #224 : nettoyer le bruit systemd/ZFS Poppy hors scope backup.

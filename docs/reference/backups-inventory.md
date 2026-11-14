# Inventaire des sauvegardes

Dernier audit initial : 2026-05-23.

> **Audit live avant déménagement du 2026-10-20 :** voir [`AUDIT-DEMENAGEMENT-2026-10-20.md`](../history/audits/2026-10-20-backups-before-move.md). Il confirme 25 dépôts actifs récents et structurellement sains, mais signale l'absence de PBS/images machine, le backup manquant de Browallia, le prune Marigold en échec et une couverture monitoring incomplète. Les tableaux historiques ci-dessous ne constituent pas une certification de l'état actuel.

Ce document rassemble l’historique et les déclarations de backups connus dans `infra`. Il sert à préparer les changements de rétention, les alertes et le rapport hebdomadaire, mais ses tableaux ne certifient pas l’état courant : consulter les inventaires et runbooks des hosts actuels et vérifier les sauvegardes avant toute intervention.

Voir aussi : [`RESTORE-STRATEGY.md`](restore-strategy.md) pour la stratégie finale et les commandes de restore/smoke test.

## Politique cible

- Rétention par défaut Google Drive : **7 jours**.
- Rétention locale par défaut : **7 backups** ou **7 jours** selon le mécanisme.
- Pour garder plus d'historique, préférer `restic` avec déduplication et règles explicites plutôt que des archives full quotidiennes.
- Toute exception doit être documentée dans ce fichier avec un motif clair.
- Les CT Daisy utilisent un client OAuth Google Drive dédié, déclaré dans `hosts/daisy/secrets/daisy.yaml`, et non le client public rclone.
- Les hosts Crocus utilisent le remote partagé `gdrive_crocus`, déclaré dans `secrets/common.yaml`, avec le dossier canonique Backups `1q9urpon7tZUSdeO1UfW3kIM8feURFIYe` comme `root_folder_id`; chaque workload conserve un dépôt et un mot de passe Restic séparés.
- Les six backups workload Crocus sont monitorés par le collecteur `crocus-backup-status-metrics` sur le node (métriques `crocus_backup_*` via Node Exporter textfile), avec alertes Grafana dédiées et une section « Backups récents — Crocus » dans le rapport hebdomadaire (#634).
- Le runtime rclone Daisy est épinglé sur la release officielle `v1.74.4`; le paquet Debian reste disponible comme rollback.
- Les appels Drive Daisy utilisent `pacer_min_sleep=200ms` et `pacer_burst=1` pour limiter les pointes sous le quota du projet dédié.

## Vue synthétique

| Host | Service / app | Mécanisme | Fréquence | Destination | Rétention actuelle | Cible | Dernier état connu | Risque / action |
|---|---|---|---|---|---|---|---|---|
| `marigold` | Essentials (`~/c`, `~/tries`, branding) | `restic` via launchd | quotidien `14:00` | `rclone:gdrive_backup:marigold-essentials` | 7 daily / 4 weekly / 12 monthly | 7/4/12 | OK, snapshot validé `a560e04e` | source de vérité dans `hosts/marigold/backups/marigold-essentials/` |
| `dandelion` | Gitea | `pg_dump` + snapshot `restic` cohérent | Restic `03:00` + jitter 10 min | `rclone:gdrive:gitea-restic` | 7 daily / 4 weekly / 6 monthly | 7/4/6 | snapshot `87dcf13e` validé le 2026-07-24 ; monitoring convergé sous #637 | surveiller backup, prune et check via Node Exporter |
| `calendula` | MimiRemind SQLite (chemins runtime Reminderd conservés) | copie cohérente SQLite + `restic` | `01:10` + jitter 10 min | `rclone:gdrive_crocus:calendula-reminderd` | 1 snapshot | 7 daily | OK, snapshot `6e095a07`, check 100 %, restore SQLite validé, timer actif (#628) | surveiller le premier run automatique |
| `clover` | CLIProxyAPI config/auth | staging stable + validation JSON + `restic` | `01:30` + jitter 10 min | `rclone:gdrive_crocus:clover-cliproxyapi` | 2 snapshots | 7 daily | OK, snapshots `50b37b61`/`cb8ee13a`, check 100 %, restore validé, timer actif (#629) | surveiller le premier run automatique |
| `bellflower` | Matrix Google Messages bridge (core partagé sur Larkspur) | pause bornée du bridge + SQLite online backup + `restic` | `01:50` + jitter 10 min | `rclone:gdrive_crocus:bellflower-matrix-gmessages` | 7 snapshots | 7 daily | OK, contrat bridge-only, snapshot `2d4f04b9`, restore isolé validé, timer actif (#784) | surveiller le prochain run automatique et la durée de pause |
| `fuchsia` | Tuwunel + Matrix Meta | pause bornée des containers + SQLite online backup + `restic` | `02:10` + jitter 10 min | `rclone:gdrive_crocus:fuchsia-matrix-meta` | 1 snapshot | 7 daily | OK, `4e669e75`, check 100 %, restore validé, timer actif (#631) | surveiller le premier run automatique et la durée de pause |
| `carnation` | Matrix Instagram | pause bornée du container + SQLite online backup + `restic` | `02:30` + jitter 10 min | `rclone:gdrive_crocus:carnation-matrix-instagram` | 1 snapshot | 7 daily | OK, `96156bbb`, check 100 %, restore validé, timer actif (#632) | surveiller le premier run automatique et la durée de pause |
| `larkspur` | Matrix homeserver (Tuwunel + TLS + Element) | pause bornée du homeserver + copie RocksDB/media durable + `restic` | `02:50` + jitter 10 min | `rclone:gdrive_crocus:larkspur-matrix-core` | 7 snapshots | 7 daily | OK, Element généré exclu, snapshot `10af45c4`, restore isolé validé, timer actif (#784) | surveiller le prochain run automatique et la durée de pause |
| `daisy/lotus` | Garage S3 | `restic` | quotidien `01:20 UTC` + jitter | `rclone:gdrive_capsule:garage` | 7 daily | 7 daily | OK, restored from poppy; includes `tts-models` bucket | source canonique actuelle |
| `poppy` | Garage S3 | `restic` | quotidien `01:20` | `rclone:gdrive_capsule:garage` | 7 daily | 7 daily | OK, 7 snapshots | ancienne référence pré-migration |
| `poppy` | Twenty | `restic` | quotidien `01:40` | `rclone:gdrive_capsule:twenty` | 7 daily | 7 daily | OK, 7 snapshots après correction stale locks | surveiller le prochain run automatique |
| `poppy` | Memos | `restic` | quotidien `02:00` | `rclone:gdrive_capsule:memos` | 7 daily | 7 daily | OK, 7 snapshots | ras |
| `poppy` | Inspiration canonique | `restic` | quotidien `02:50` | `rclone:gdrive_capsule:inspiration` | 7 daily | 7 daily | OK, timer actif | service canonique |
| `poppy` | Brand canonique | `restic` | quotidien `03:15` | `rclone:gdrive_capsule:brand` | 5 snapshots | 7 daily | OK, timer actif, scrape success=1 | couvre PocketBase/`.local`; assets dans Garage bucket `brand` |
| `poppy` | J12Z content media assets | `restic` | quotidien via Garage | `rclone:gdrive_capsule:garage` | hérite Garage | 7 daily | OK si `garage-restic-backup.timer` actif | bucket Garage `j12z-assets` inclus dans `/root/apps/garage/data` |
| `daisy/lotus` | Pocket TTS model artifacts | `restic` via Garage | quotidien via Garage | `rclone:gdrive_capsule:garage` | hérite Garage | 7 daily | OK, bucket `tts-models` provisionné | modèles privés, accès via key `tts-models-app` |
| `poppy` | OSS Observatory canonique | `restic` | quotidien `03:25` | `rclone:gdrive_capsule:oss` | 6 snapshots | 7 daily | OK, timer actif, scrape success=1 | couvre PocketBase `/root/apps/oss/data` |
| `poppy` | Prune restic central | `restic forget --prune` | quotidien `03:30` | repos restic Poppy | `KEEP_DAYS=7` | inclure tous les repos | OK | surveillé par alertes + métrique snapshots |
| `poppy` | Métrique snapshots Restic | `restic snapshots --json` vers Node Exporter textfile | quotidien `04:45` | `restic_snapshots_count{repo=...}` | OK | repos Poppy exposés, dont `brand` et `oss` | OK, scrape success=1 | alerte si >8 snapshots |
| `whitelily` (retirée) | archive finale n8n | archive `.tar.gz` + hash | arrêtée | dossier Google Drive `n8n` | conservation jusqu'au 2026-10-20 minimum | revue explicite | checksum, extraction et import PostgreSQL validés le 2026-07-21 | ne pas supprimer la clé n8n avant les archives |
| `myosotis` | Alerting infra | Grafana + VictoriaMetrics | continu | email + Telegram (+ Slack fallback) | n/a | email + Telegram | alertes + rapport hebdo provisionnés | surveiller premier run auto |

## Détails par host

### `dandelion` — Gitea

Sources déclaratives :

- `hosts/dandelion/services/gitea/gitea-restic-backup.nix`
- `hosts/dandelion/services/gitea/scripts/gitea-restic-backup.sh`
- `hosts/dandelion/services/gitea/scripts/gitea-restic-restore-smoke.sh`
- `hosts/dandelion/configuration.nix`
- `docs/guides/gitea-backup-restore.md`

Configuration Restic :

- Service : `gitea-restic-backup.service`
- Timer : `gitea-restic-backup.timer`
- Planning : `*-*-* 03:00:00` avec `RandomizedDelaySec=10min` (départ au plus tard vers 03:10)
- Repository : `rclone:gdrive:gitea-restic`
- Snapshot : `/var/lib/gitea` + dump PostgreSQL custom + manifeste
- Rétention : 7 daily / 4 weekly / 6 monthly
- Prune : dimanche 06:30, dans une unité séparée
- Check : samedi 07:00 avec lecture échantillonnée de 5%
- Secret : `gitea_restic/password` dans le manifeste SOPS Dandelion

État post-cutover :

- l'ancien `gitea-backup.timer` n'est plus déclaré sur le LXC canonique ;
- Node Exporter expose les unités `gitea-restic-backup`, `gitea-restic-prune` et `gitea-restic-check` ;
- le run du 2026-07-24 a créé le snapshot cohérent `87dcf13e` et terminé avec `status=0/SUCCESS` ;
- PBS reste hors scope : aucun storage PBS n'est configuré dans le cluster.

Mesures 2026-07-22 :

- état Gitea : environ 10.36 GB ; PostgreSQL : environ 977 MB ;
- archives locales historiques : environ 32 GB ;
- dump PostgreSQL custom : 473 MB en 111 secondes ;
- dernière archive historique : environ 10.7 GB ;
- OAuth Drive dédié et archive du 22 juillet validés sous #616.

### `poppy` — historique Restic apps et PBS retiré

> État historique uniquement : `poppy` est hors service, le storage cluster `pbs-poppy` et son job all-VM ont été retirés, et les apps actives ont migré vers les CT Daisy.

Sources déclaratives historiques :

- `hosts/poppy/BACKUP_MATRIX.md`
- `hosts/poppy/scripts/restic/*.sh`
- `hosts/poppy/systemd/*restic*`
- `hosts/poppy/justfile`
- `hosts/poppy/runbook.md`

Configuration historique avant migration :

| Repo | Service | Timer | Destination | Source déclarée |
|---|---|---|---|---|
| `garage` | `garage-restic-backup.service` | `01:20` | `rclone:gdrive_capsule:garage` | `/root/apps/garage/data` |
| `twenty` | `twenty-restic-backup.service` | `01:40` | `rclone:gdrive_capsule:twenty` | volumes Twenty |
| `imagia` canonique | `imagia-restic-backup.service` | `03:05` | `rclone:gdrive_capsule:imagia` | `/root/apps/imagia/.local` |
| `memos` | `memos-restic-backup.service` | `02:00` | `rclone:gdrive_capsule:memos` | `/root/apps/memos/data` |
| `inspiration` canonique | `inspiration-restic-backup.service` | `02:50` | `rclone:gdrive_capsule:inspiration` | `/root/apps/inspiration` |
| `brand` canonique | `brand-restic-backup.service` | `03:15` | `rclone:gdrive_capsule:brand` | `/root/apps/brand` (hors `compose.yml`/`.env`) |
| `oss` canonique | `oss-restic-backup.service` | `03:25` | `rclone:gdrive_capsule:oss` | `/root/apps/oss/data` |

Prune central :

- Service : `restic-prune.service`
- Timer : `restic-prune.timer`
- Planning : `*-*-* 03:30:00`
- Script : `hosts/poppy/scripts/restic/restic-prune.sh`
- Règle : `--keep-daily 7 --prune`

Métrique snapshots :

- Service : `restic-snapshots-metrics.service`
- Timer : `restic-snapshots-metrics.timer`
- Planning : `*-*-* 04:45:00` avec délai aléatoire 10 min, après la fenêtre de prune.
- Script : `hosts/poppy/scripts/restic/restic-snapshots-metrics.sh`
- Exposition : Node Exporter textfile collector, métrique `restic_snapshots_count{host="poppy",repo="..."}`.

Mesures audit initial :

- Disque root `poppy` : **43%** utilisé, 489G libres.
- `garage` : 7 snapshots, dernier `2026-05-23T01:21:34+02:00`.
- `memos` : 7 snapshots, dernier `2026-05-23T02:01:34+02:00`.
- `twenty` : **47 snapshots**, dernier `2026-05-23T01:44:14+02:00`.
- Journal prune : `twenty prune failed`.

Correction `twenty` du 2026-05-26 :

- Cause : locks restic stale laissés par d'anciens runs interrompus côté repo `rclone:gdrive_capsule:twenty`.
- Correctif : `restic unlock` avant `forget --prune` dans le script Twenty et le prune central, avec `XDG_CACHE_HOME=/root/.cache` pour éviter les runs sans cache.
- Validation : `restic-prune.service` relancé, 43 anciens snapshots supprimés, `twenty` revenu à **7 snapshots**.

Correction prune central / legacy du 2026-05-26 :


Risque restant :


Actions recommandées :

1. Vérifier que tous les repos restent à 7 snapshots attendus.
2. Ajouter les alertes de santé backup pour détecter automatiquement les futurs écarts.

### `whitelily` — archive n8n retirée

Whitelily a été déprovisionnée dans #609. Les timers, services et scrapes ne sont plus actifs.

Dernière archive contrôlée :

- `n8n_migration_20260720_000046.tar.gz` dans le dossier Google Drive `n8n` ;
- checksum SHA-256 valide ;
- extraction valide ;
- import PostgreSQL isolé valide avec 108 tables, 159 workflows et 143 exécutions ;
- manifest SOPS conservé avec la clé de chiffrement jusqu'à la revue du 2026-10-20.

Le contrat d'archive est documenté dans `hosts/whitelily/BACKUP_RESTORE.md`.

### `myosotis` — Monitoring et alerting

Sources déclaratives :

- `hosts/myosotis/configuration.nix`
- `hosts/myosotis/services/monitoring/dashboards/poppy-storage.json`
- `hosts/myosotis/alerts-runbook.md`
- `hosts/myosotis/monitoring-targets.nix`

Configuration actuelle :

- VictoriaMetrics scrape les hosts explicitement inscrits dans la politique `hosts/myosotis/monitoring-targets.nix` ; l’identité de ces machines reste canonique dans leurs `inventory.yaml`.
- Grafana provisionne les contact points : `email`, `telegram` et `slack`.
- Policy actuelle : `critical` vers email + Telegram (+ Slack fallback), warning/info vers Slack.
- Alertes ressources : disque, RAM, CPU, host unreachable, reboot.
- Alertes santé backup provisionnées : service backup/prune `failed`, timer backup/prune inactif, timer attendu absent des métriques, timer quotidien trop ancien (>36h), repo Restic avec plus de 8 snapshots, collecte snapshots Restic en échec ou trop ancienne.
- Rapport hebdomadaire `backup-weekly-report.timer` : dimanche 09:00 vers email + Telegram.
- Les alertes et le rapport backup s'appuient sur `node_systemd_unit_state`, `node_systemd_timer_last_trigger_seconds`, `restic_snapshots_count`, `restic_snapshots_scrape_success`, `restic_snapshots_metrics_last_run_seconds`, `up` et les métriques disque Node Exporter.

Actions recommandées :

1. Surveiller la première exécution automatique du rapport hebdomadaire.
2. Utiliser `docs/reference/restore-strategy.md` comme point d'entrée restore.
3. Vérifier que `restic_snapshots_count` reste à 7 snapshots par repo, que `restic_snapshots_scrape_success` reste à `1`, et que `restic_snapshots_metrics_last_run_seconds` reste récent après les runs quotidiens Poppy.

## Checks manuels utiles

### Gitea / dandelion

```bash
ssh dandelion 'systemctl status gitea-restic-backup.timer --no-pager'
ssh dandelion 'sudo journalctl -u gitea-restic-backup.service -n 80 --no-pager'
ssh dandelion 'systemctl status gitea-restic-prune.timer gitea-restic-check.timer --no-pager'
ssh dandelion 'df -h / /var/backups/gitea-restic'
```

### Poppy / restic

```bash
just --justfile hosts/poppy/justfile snapshots
ssh poppy 'systemctl list-timers --all | grep restic'
ssh poppy 'journalctl -u restic-prune.service -n 80 --no-pager'
ssh poppy 'journalctl -u restic-snapshots-metrics.service -n 80 --no-pager'
ssh poppy 'curl -fsS http://127.0.0.1:9100/metrics | grep -E "restic_snapshots_count|restic_snapshots_scrape_success|restic_snapshots_metrics_last_run_seconds" || true'
ssh poppy 'systemctl --failed --no-pager'
```

### Archive n8n retirée

Aucun check runtime Whitelily n'est attendu. Utiliser `hosts/whitelily/BACKUP_RESTORE.md` pour la conservation et les preuves de validation.

### Monitoring / myosotis

```bash
ssh myosotis 'curl -fsS http://127.0.0.1:8428/api/v1/targets | jq -c .status'
ssh myosotis 'curl -fsS "http://127.0.0.1:8428/api/v1/query?query=up{host=\"poppy\"}" | jq -c .data.result'
ssh myosotis 'curl -G -fsS http://127.0.0.1:8428/api/v1/query --data-urlencode "query=restic_snapshots_count{host=\"poppy\"}" | jq -c .data.result'
```

## Issues liées

- `#211` : réduire les rétentions Google Drive à 7 jours par défaut.
- `#212` : corriger le prune restic `twenty` sur `poppy`.
- `#213` : aligner le prune central Poppy et nettoyer les unités legacy.
- `#214` : ajouter Telegram aux alertes Grafana.
- `#215` : ajouter les alertes de santé backup.
- `#216` : créer le rapport hebdomadaire email + Telegram.
- `#217` : documenter la stratégie finale et valider les restores critiques.
- `#226` : ajouter timer missing + métrique `restic_snapshots_count`.

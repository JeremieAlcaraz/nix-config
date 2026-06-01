# Inventaire des backups infra

Dernier audit initial : 2026-05-23.

Ce document est la source de vérité humaine pour les backups connus dans le repo `infra`. Il sert à préparer les changements de rétention, les alertes, et le rapport hebdomadaire.

Voir aussi : [`RESTORE-STRATEGY.md`](./RESTORE-STRATEGY.md) pour la stratégie finale et les commandes de restore/smoke test.

## Politique cible

- Rétention par défaut Google Drive : **7 jours**.
- Rétention locale par défaut : **7 backups** ou **7 jours** selon le mécanisme.
- Pour garder plus d'historique, préférer `restic` avec déduplication et règles explicites plutôt que des archives full quotidiennes.
- Toute exception doit être documentée dans ce fichier avec un motif clair.

## Vue synthétique

| Host | Service / app | Mécanisme | Fréquence | Destination | Rétention actuelle | Cible | Dernier état connu | Risque / action |
|---|---|---|---|---|---|---|---|---|
| `dandelion` | Gitea | archive `.tar.gz` + hash, upload `rclone` | quotidien `02:00` | `gdrive:gitea` | local 7 backups, Drive 7 jours | Drive 7 jours | OK, dernier run 2026-05-23 | déployer puis laisser le prochain run supprimer >7 jours |
| `poppy` | Garage S3 | `restic` | quotidien `01:20` | `rclone:gdrive_capsule:garage` | 7 daily | 7 daily | OK, 7 snapshots | garder comme référence |
| `poppy` | Twenty | `restic` | quotidien `01:40` | `rclone:gdrive_capsule:twenty` | 7 daily | 7 daily | OK, 7 snapshots après correction stale locks | surveiller le prochain run automatique |
| `poppy` | Prompt-lib-img legacy / rollback-only | `restic` | quotidien `01:40` | `rclone:gdrive_capsule:prompt-lib-img` | 7 daily via script dédié + prune central | 7 daily centralisé | OK, alias public retiré | conserver sans suppression jusqu'à issue cleanup explicite |
| `poppy` | Imagia canonique | `restic` | quotidien `03:05` | `rclone:gdrive_capsule:imagia` | 7 daily via prune central | 7 daily centralisé | OK, timer actif | service canonique; garder prompt-lib-img backup actif pendant rollback |
| `poppy` | Memos | `restic` | quotidien `02:00` | `rclone:gdrive_capsule:memos` | 7 daily | 7 daily | OK, 7 snapshots | ras |
| `poppy` | Vikunja | `restic` | quotidien `02:20` | `rclone:gdrive_capsule:vikunja` | 7 daily | 7 daily | OK, 7 snapshots | legacy reset-failed via apply |
| `poppy` | Moodboard legacy retired | `restic` | arrêté le 2026-06-01 | `rclone:gdrive_capsule:moodboard` | 7 daily | conserver repo jusqu'à cleanup destructif explicite | OK, snapshot final `46537052`; timer disabled | données/bucket/repo conservés, pas de suppression sans confirmation |
| `poppy` | Inspiration canonique | `restic` | quotidien `02:50` | `rclone:gdrive_capsule:inspiration` | 7 daily | 7 daily | OK, timer actif | service canonique; moodboard backup arrêté après snapshot final |
| `poppy` | Prune restic central | `restic forget --prune` | quotidien `03:30` | repos restic Poppy | `KEEP_DAYS=7` | inclure tous les repos | OK | surveillé par alertes + métrique snapshots |
| `poppy` | Métrique snapshots Restic | `restic snapshots --json` vers Node Exporter textfile | quotidien `04:45` | `restic_snapshots_count{repo=...}` | n/a | 8 repos Poppy exposés | ajouté | alerte si >8 snapshots |
| `whitelily` | n8n migration backup | archive `.tar.gz` + hash, upload `rclone` | quotidien `00:00` | `gdrive:n8n` | local 7 backups, Drive 7 jours | Drive 7 jours | OK, dernier run 2026-05-23 | clarifier les doublons n8n |
| `whitelily` | n8n data backup | archive locale | quotidien `daily` + délai 1h | `/var/backup/n8n` | 7 derniers fichiers | 7 fichiers | actif | clarifier avec backup principal |
| `whitelily` | PostgreSQL n8n | `services.postgresqlBackup` | quotidien | `/var/backup/postgresql` | non audité ici | à documenter | actif déclaratif | clarifier doublons |
| `myosotis` | Alerting infra | Grafana + VictoriaMetrics | continu | email + Telegram (+ Slack fallback) | n/a | email + Telegram | alertes + rapport hebdo provisionnés | surveiller premier run auto |

## Détails par host

### `dandelion` — Gitea

Sources déclaratives :

- `hosts/dandelion/gitea-backup.nix`
- `hosts/dandelion/configuration.nix`
- `docs/GITEA-BACKUP-RESTORE.md`

Configuration actuelle :

- Service : `gitea-backup.service`
- Timer : `gitea-backup.timer`
- Planning : `*-*-* 02:00:00` avec `RandomizedDelaySec=5min`
- Répertoire local : `/var/backups/gitea`
- Log : `/var/log/gitea-backup.log`
- Destination Drive : `gdrive:gitea`
- Rétention locale : `retentionLocal = 7`
- Rétention Drive : `retentionGdrive = 7`

Mesures audit initial :

- `gitea-backup.timer` actif et enabled.
- Derniers runs journalctl observés OK les 2026-05-21, 2026-05-22 et 2026-05-23.
- Taille Drive observée : **62.808 GiB**, **182 objets**.
- Taille d'une archive récente : environ **2.0 à 2.1 GiB**.
- `/var/backups/gitea` local : **4K** après nettoyage local.
- Disque root `dandelion` : **80%** utilisé, 6.0G libres.

Risque :

- Le disque root de `dandelion` est déjà au seuil d'alerte 80%, mais les backups locaux ne semblent pas être la cause principale.
- Les anciennes archives Drive restent présentes jusqu'au prochain run déployé du backup, qui exécutera le prune `rclone delete --min-age 7d`.

Action recommandée :

1. Déployer la configuration sur `dandelion`.
2. Vérifier après le prochain run que les objets Drive de plus de 7 jours sont supprimés.
3. En amélioration future, envisager une migration vers `restic` pour conserver plus d'historique avec déduplication.

### `poppy` — Restic apps et PBS

Sources déclaratives :

- `hosts/poppy/BACKUP_MATRIX.md`
- `hosts/poppy/scripts/restic/*.sh`
- `hosts/poppy/systemd/*restic*`
- `hosts/poppy/justfile`
- `hosts/poppy/runbook.md`

Configuration actuelle :

| Repo | Service | Timer | Destination | Source déclarée |
|---|---|---|---|---|
| `garage` | `garage-restic-backup.service` | `01:20` | `rclone:gdrive_capsule:garage` | `/root/apps/garage/data` |
| `twenty` | `twenty-restic-backup.service` | `01:40` | `rclone:gdrive_capsule:twenty` | volumes Twenty |
| `prompt-lib-img` legacy / rollback-only | `prompt-lib-img-restic-backup.service` | `01:40` | `rclone:gdrive_capsule:prompt-lib-img` | `/root/apps/prompt-lib-img/.local` |
| `imagia` canonique | `imagia-restic-backup.service` | `03:05` | `rclone:gdrive_capsule:imagia` | `/root/apps/imagia/.local` |
| `memos` | `memos-restic-backup.service` | `02:00` | `rclone:gdrive_capsule:memos` | `/root/apps/memos/data` |
| `vikunja` | `vikunja-restic-backup.service` | `02:20` | `rclone:gdrive_capsule:vikunja` | `/root/apps/vikunja/data` |
| `moodboard` legacy retired | `moodboard-restic-backup.service` | arrêté le 2026-06-01 | `rclone:gdrive_capsule:moodboard` | `/root/apps/moodboard` |
| `inspiration` canonique | `inspiration-restic-backup.service` | `02:50` | `rclone:gdrive_capsule:inspiration` | `/root/apps/inspiration` |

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
- Repos exposés : `garage`, `twenty`, `prompt-lib-img`, `imagia`, `memos`, `vikunja`, `moodboard`, `inspiration`.

Mesures audit initial :

- Disque root `poppy` : **43%** utilisé, 489G libres.
- `garage` : 7 snapshots, dernier `2026-05-23T01:21:34+02:00`.
- `memos` : 7 snapshots, dernier `2026-05-23T02:01:34+02:00`.
- `vikunja` : 7 snapshots, dernier `2026-05-23T02:20:34+02:00`.
- `twenty` : **47 snapshots**, dernier `2026-05-23T01:44:14+02:00`.
- Journal prune : `twenty prune failed`.
- Unité legacy cassée visible : `vikunja-backup.timer` `not-found failed`.

Correction `twenty` du 2026-05-26 :

- Cause : locks restic stale laissés par d'anciens runs interrompus côté repo `rclone:gdrive_capsule:twenty`.
- Correctif : `restic unlock` avant `forget --prune` dans le script Twenty et le prune central, avec `XDG_CACHE_HOME=/root/.cache` pour éviter les runs sans cache.
- Validation : `restic-prune.service` relancé, 43 anciens snapshots supprimés, `twenty` revenu à **7 snapshots**.

Correction prune central / legacy du 2026-05-26 :

- `prompt-lib-img` est ajouté au prune central `restic-prune.timer`, en complément du prune local déjà présent dans son script dédié. Depuis la migration Imagia, ce repo est legacy / rollback-only et ne doit pas être supprimé sans issue cleanup explicite.
- Le déploiement Poppy exécute désormais un `systemctl reset-failed` idempotent sur les timers legacy désactivés (`memos-backup`, `memos-s3-backup`, `twenty-backup`, `backup-moodboard`, `vikunja-backup`).

Risque restant :

- Surveiller le prochain run automatique `restic-prune.timer` pour confirmer que `prompt-lib-img` legacy et `imagia` canonique restent à la rétention attendue sans rate limit Drive.

Actions recommandées :

1. Vérifier que tous les repos restent à 7 snapshots attendus.
2. Ajouter les alertes de santé backup pour détecter automatiquement les futurs écarts.

### `whitelily` — n8n

Sources déclaratives :

- `hosts/whitelily/n8n-backup.nix`
- `hosts/whitelily/configuration.nix`
- `hosts/whitelily/n8n.nix`

Backup principal `n8n-backup` :

- Service : `n8n-backup.service`
- Timer : `n8n-backup.timer`
- Planning : `*-*-* 00:00:00`
- Répertoire local : `/var/backups/n8n`
- Log : `/var/log/n8n-backup.log`
- Destination Drive : `gdrive:n8n`
- Rétention locale : `retentionLocal = 7`
- Rétention Drive : `retentionGdrive = 7`

Autres backups déclarés :

- `backup-n8n-data.timer` : archive locale quotidienne de `/var/lib/n8n`, garde les 7 derniers fichiers.
- `services.postgresqlBackup` : dump quotidien de la DB `n8n` vers `/var/backup/postgresql`.

Mesures audit initial :

- Disque root `whitelily` : **70%** utilisé.
- `n8n-backup.timer` actif.
- `backup-n8n-data.timer` actif.
- Backups locaux observés : 7 archives récentes, environ 41 MiB chacune, total local 274M.
- Derniers runs `n8n-backup.service` observés OK les 2026-05-22 et 2026-05-23.

Risque :

- Les trois mécanismes n8n doivent être clarifiés pour distinguer redondance volontaire et doublon inutile.
- Les anciennes archives Drive restent présentes jusqu'au prochain run déployé du backup, qui exécutera le prune `rclone delete --min-age 7d`.

Actions recommandées :

1. Déployer la configuration sur `whitelily`.
2. Vérifier après le prochain run que les objets Drive de plus de 7 jours sont supprimés.
3. Documenter le rôle exact de `n8n-backup`, `backup-n8n-data` et `postgresqlBackup`.
4. Supprimer ou conserver explicitement les doublons après validation restore.

### `myosotis` — Monitoring et alerting

Sources déclaratives :

- `hosts/myosotis/configuration.nix`
- `hosts/myosotis/dashboards/poppy-storage.json`
- `docs/RUNBOOK-ALERTES.md`
- `config.nix`

Configuration actuelle :

- VictoriaMetrics scrape les hosts listés dans `config.nix > tailscale.monitoredHosts`, dont `poppy`.
- Grafana provisionne les contact points : `email`, `telegram` et `slack`.
- Policy actuelle : `critical` vers email + Telegram (+ Slack fallback), warning/info vers Slack.
- Alertes ressources : disque, RAM, CPU, host unreachable, reboot.
- Alertes santé backup provisionnées : service backup/prune `failed`, timer backup/prune inactif, timer attendu absent des métriques, timer quotidien trop ancien (>36h), repo Restic avec plus de 8 snapshots, collecte snapshots Restic en échec ou trop ancienne.
- Rapport hebdomadaire `backup-weekly-report.timer` : dimanche 09:00 vers email + Telegram.
- Les alertes et le rapport backup s'appuient sur `node_systemd_unit_state`, `node_systemd_timer_last_trigger_seconds`, `restic_snapshots_count`, `restic_snapshots_scrape_success`, `restic_snapshots_metrics_last_run_seconds`, `up` et les métriques disque Node Exporter.

Actions recommandées :

1. Surveiller la première exécution automatique du rapport hebdomadaire.
2. Utiliser `docs/backups/RESTORE-STRATEGY.md` comme point d'entrée restore.
3. Vérifier que `restic_snapshots_count` reste à 7 snapshots par repo, que `restic_snapshots_scrape_success` reste à `1`, et que `restic_snapshots_metrics_last_run_seconds` reste récent après les runs quotidiens Poppy.

## Checks manuels utiles

### Gitea / dandelion

```bash
ssh dandelion 'systemctl status gitea-backup.timer --no-pager'
ssh dandelion 'sudo journalctl -u gitea-backup.service -n 80 --no-pager'
ssh dandelion 'sudo du -sh /var/backups/gitea'
ssh dandelion 'df -h / /var/backups/gitea'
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

### n8n / whitelily

```bash
ssh whitelily 'systemctl status n8n-backup.timer backup-n8n-data.timer --no-pager'
ssh whitelily 'sudo journalctl -u n8n-backup.service -n 80 --no-pager'
ssh whitelily 'sudo du -sh /var/backups/n8n /var/backup/n8n /var/backup/postgresql 2>/dev/null || true'
```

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

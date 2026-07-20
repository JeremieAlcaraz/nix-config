# Stratégie finale backup, alerting et restore

Dernière mise à jour : 2026-07-19.

Validation runtime la plus récente : [`RESTORE-VALIDATION-2026-07-19.md`](./RESTORE-VALIDATION-2026-07-19.md). Elle couvre l'intégrité des composants ; les validations applicatives de bout en bout restent suivies dans #473 et #576–#580. Les anciennes lignes Poppy ci-dessous restent historiques et seront consolidées dans #474.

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
| `dandelion` | Gitea PostgreSQL + `/var/lib/gitea` + config + clés SSH | `gitea-backup.timer` vers `gdrive:gitea` | `scripts/restore-gitea.sh` ou script inclus dans l'archive | timer actif, derniers logs OK, intégrité SHA256 d'une archive |
| `whitelily` | n8n DB + données locales | `n8n-backup.timer`, `backup-n8n-data.timer`, `services.postgresqlBackup` | restore manuel DB + données selon rôle du mécanisme | timers actifs, logs OK, archives locales présentes |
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
ssh dandelion 'systemctl status gitea-backup.timer --no-pager'
ssh dandelion 'systemctl list-timers gitea-backup.timer --all --no-pager'
ssh dandelion 'sudo journalctl -u gitea-backup.service -n 80 --no-pager'
ssh dandelion 'sudo ls -lh /var/backups/gitea | tail -20'
```

Vérifier l'intégrité d'une archive locale si présente :

```bash
ssh dandelion 'cd /var/backups/gitea && sudo sha256sum -c <archive>.tar.gz.sha256'
```

### n8n / whitelily

```bash
ssh whitelily 'systemctl status n8n-backup.timer backup-n8n-data.timer --no-pager'
ssh whitelily 'systemctl list-timers n8n-backup.timer backup-n8n-data.timer --all --no-pager'
ssh whitelily 'sudo journalctl -u n8n-backup.service -n 80 --no-pager'
ssh whitelily 'sudo journalctl -u backup-n8n-data.service -n 80 --no-pager'
ssh whitelily 'sudo du -sh /var/backups/n8n /var/backup/n8n /var/backup/postgresql 2>/dev/null || true'
```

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

Guide complet : `docs/GITEA-BACKUP-RESTORE.md`.

Commande interactive recommandée sur `dandelion` :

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

### n8n

Les mécanismes n8n ont des rôles complémentaires :

- `n8n-backup.timer` : archive migration complète vers Google Drive, avec DB PostgreSQL `n8n`.
- `backup-n8n-data.timer` : archive locale de `/var/lib/n8n`.
- `services.postgresqlBackup` : dumps DB vers `/var/backup/postgresql`.

Restore recommandé en incident :

1. Arrêter `n8n.service`.
2. Restaurer la DB depuis le dump le plus récent disponible.
3. Restaurer `/var/lib/n8n` depuis l'archive locale si nécessaire.
4. Redémarrer `n8n.service` et vérifier l'UI / les workflows.

Commandes de départ :

```bash
ssh whitelily 'sudo systemctl stop n8n.service'
ssh whitelily 'sudo ls -lh /var/backups/n8n /var/backup/n8n /var/backup/postgresql 2>/dev/null || true'
ssh whitelily 'sudo systemctl start n8n.service'
```

## Validation effectuée le 2026-05-26

- `dandelion` : `gitea-backup.timer` actif ; derniers runs `gitea-backup.service` terminés avec succès.
- `whitelily` : `n8n-backup.timer` et `backup-n8n-data.timer` actifs ; derniers services terminés avec succès.
- `myosotis` : alertes backup en état normal et rapport hebdomadaire envoyé par email + Telegram.

## Suivi restant

- #226 : ajouter une alerte timer missing et exposer `restic_snapshots_count` pour une vérification quantitative fine des snapshots Restic.
- #224 : nettoyer le bruit systemd/ZFS Poppy hors scope backup.

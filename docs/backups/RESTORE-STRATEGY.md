# Stratégie finale backup, alerting et restore

Dernière mise à jour : 2026-05-31.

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
| `poppy` | Garage S3 | `garage-restic-backup.timer` | restore Garage en premier pour apps S3-dépendantes | snapshots Restic lisibles |
| `poppy` | Memos | `memos-restic-backup.timer` | `just --justfile hosts/poppy/justfile restore-stack app=memos` | snapshots Restic lisibles |
| `poppy` | Vikunja | `vikunja-restic-backup.timer` | `just --justfile hosts/poppy/justfile restore-stack app=vikunja` | snapshots Restic lisibles |
| `poppy` | Moodboard rollback | `moodboard-restic-backup.timer` | `just --justfile hosts/poppy/justfile restore-stack app=moodboard` | snapshots Restic lisibles |
| `poppy` | Inspiration runtime | `inspiration-restic-backup.timer` | `just --justfile hosts/poppy/justfile restore-stack app=inspiration` | snapshots Restic lisibles |
| `poppy` | Twenty | `twenty-restic-backup.timer` | `just --justfile hosts/poppy/justfile restore-stack app=twenty` | snapshots Restic lisibles |
| `poppy` | Prompt-lib-img metadata | `prompt-lib-img-restic-backup.timer` | `just --justfile hosts/poppy/justfile restore-latest-ai app=prompt-lib-img` | snapshots Restic lisibles |
| `poppy` | Imagia metadata | `imagia-restic-backup.timer` vers `rclone:gdrive_capsule:imagia` | `just --justfile hosts/poppy/justfile restore-stack app=imagia` ou `restore-latest-ai app=imagia` | snapshots Restic lisibles, restore testable vers `/tmp` |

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
just --justfile hosts/poppy/justfile restore-stack app=moodboard
just --justfile hosts/poppy/justfile restore-stack app=inspiration
just --justfile hosts/poppy/justfile restore-stack app=twenty
just --justfile hosts/poppy/justfile restore-stack app=vikunja
just --justfile hosts/poppy/justfile restore-stack app=imagia
just --justfile hosts/poppy/justfile restore-latest-ai app=prompt-lib-img
just --justfile hosts/poppy/justfile restore-latest-ai app=imagia
```

Règle d'or : restaurer Garage avant `memos`, `moodboard`, `inspiration` ou `twenty` si les objets S3 sont concernés.

Note migration : `inspiration` restaure vers `/root/apps/inspiration` et redémarre `inspiration.service`. Les snapshots froids initiaux du repo `inspiration` peuvent encore contenir des chemins `/root/apps/moodboard`; les scripts de restore gèrent ce fallback sans écrire dans `/root/apps/moodboard`.

Note migration : `imagia` restaure vers `/root/apps/imagia/.local` et redémarre `imagia.service`. Les snapshots initiaux du repo `imagia` peuvent contenir des chemins `/root/apps/prompt-lib-img/.local`; les scripts de restore gèrent ce fallback sans écrire dans `/root/apps/prompt-lib-img`.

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
- `poppy` : lecture Restic via `just snapshots` partiellement validée ; repos `garage`, `vikunja`, `moodboard`, `twenty`, `prompt-lib-img` observés à 7 snapshots. La lecture `memos` a été interrompue par un rate-limit Google Drive/rclone pendant ce contrôle, sans signal d'alerte runtime associé.
- `poppy` / migration Inspiration : le repo `inspiration` est surveillé et restaurable vers `/root/apps/inspiration`; son timer est actif en parallèle de `moodboard-restic-backup.timer` pendant la fenêtre de rollback.
- `myosotis` : alertes backup en état normal et rapport hebdomadaire envoyé par email + Telegram.

## Suivi restant

- #226 : ajouter une alerte timer missing et exposer `restic_snapshots_count` pour une vérification quantitative fine des snapshots Restic.
- #224 : nettoyer le bruit systemd/ZFS Poppy hors scope backup.

# Backup / Restore n8n — whitelily

Ce document résume les mécanismes de backup n8n et les commandes de restore de départ. La stratégie globale est documentée dans `docs/backups/RESTORE-STRATEGY.md`.

## Mécanismes

| Mécanisme | Timer / service | Destination | Rôle |
|---|---|---|---|
| Backup migration n8n | `n8n-backup.timer` / `n8n-backup.service` | local `/var/backups/n8n` + `gdrive:n8n` | archive complète orientée migration, avec dump PostgreSQL |
| Backup data local | `backup-n8n-data.timer` / `backup-n8n-data.service` | `/var/backup/n8n` | archive locale de `/var/lib/n8n`, garde les 7 derniers fichiers |
| Dump PostgreSQL | `services.postgresqlBackup` | `/var/backup/postgresql` | dump DB `n8n` géré par NixOS |

## Checks non destructifs

```bash
ssh whitelily 'systemctl status n8n-backup.timer backup-n8n-data.timer --no-pager'
ssh whitelily 'systemctl list-timers n8n-backup.timer backup-n8n-data.timer --all --no-pager'
ssh whitelily 'sudo journalctl -u n8n-backup.service -n 80 --no-pager'
ssh whitelily 'sudo journalctl -u backup-n8n-data.service -n 80 --no-pager'
ssh whitelily 'sudo du -sh /var/backups/n8n /var/backup/n8n /var/backup/postgresql 2>/dev/null || true'
```

## Restore de départ en incident

Le restore est destructif pour l'état courant de n8n : demander confirmation avant exécution.

1. Stopper n8n :

```bash
ssh whitelily 'sudo systemctl stop n8n.service'
```

2. Identifier les artefacts disponibles :

```bash
ssh whitelily 'sudo ls -lh /var/backups/n8n /var/backup/n8n /var/backup/postgresql 2>/dev/null || true'
```

3. Restaurer la DB `n8n` depuis le dump choisi.

4. Restaurer `/var/lib/n8n` depuis l'archive locale si nécessaire.

5. Redémarrer et vérifier :

```bash
ssh whitelily 'sudo systemctl start n8n.service'
ssh whitelily 'systemctl status n8n.service --no-pager'
```

## Alerting et rapport

`myosotis` alerte sur :

- `n8n-backup.service` ou `backup-n8n-data.service` en failed ;
- timers inactifs ;
- timers non déclenchés depuis plus de 36h.

Le rapport hebdomadaire `backup-weekly-report.timer` inclut `whitelily`.

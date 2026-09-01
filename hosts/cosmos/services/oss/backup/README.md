# oss backup and restore

- Strategy: Restic via `rclone:gdrive_capsule:oss`
- Timer: `oss-restic-backup.timer`
- Schedule: 03:40 UTC + up to 5m jitter
- Original restore reference: snapshot `b5518d8c` from `2026-07-06T09:55:00Z`
- Runtime source: `/opt/daisy-apps/oss/data`
- Latest verified snapshot recorded during promotion: `91d98b7e`
- Snapshot hostname: `cosmos`

- Machine-readable convergence: `config.yaml`

On a fresh CT, provide `HOST_RESTIC_PASSWORD_FILE=/secure/restic-password` to `just host-apply cosmos apply`. Existing password and rclone state are preserved by default; the apply path installs Restic, converges the pinned rclone configuration from SOPS, and enables the declared timer.

Read-only snapshot listing and isolated extraction:

```bash
ssh root@cosmos 'RESTIC_PASSWORD_FILE=/root/.config/restic/password restic snapshots --no-lock --repo rclone:gdrive_capsule:oss --host cosmos'
ssh root@cosmos 'rm -rf /tmp/oss-restore && mkdir -p /tmp/oss-restore && RESTIC_PASSWORD_FILE=/root/.config/restic/password restic restore latest --repo rclone:gdrive_capsule:oss --host cosmos --target /tmp/oss-restore'
# Validate /tmp/oss-restore/opt/daisy-apps/oss/data before any production copy.
```

Avant le cutover live, `just oss-pre-cutover-snapshot apply cosmos` produit une archive cohérente mode `0600` de la donnée active après arrêt explicite des writers. Son sidecar SHA-256, son manifest et son extraction isolée valident PocketBase 0.38.1, SQLite, le nombre de fichiers et le volume total sans remplacer les données actives.

Le drill complet approuvé utilise `just oss-restic-restore-smoke apply cosmos` : arrêt borné des writers, backup Restic manuel, restauration du dernier snapshot sous `/var/tmp`, validation SQLite via `validate-restored-backup.py`, preuve que la base active est inchangée, nettoyage et redémarrage des services historiques.

Before any active restore, stop the affected workload explicitly, restore into a temporary path first, validate ownership and application integrity, then run `just host-check cosmos`. Repository changes alone do not execute a backup or restore.

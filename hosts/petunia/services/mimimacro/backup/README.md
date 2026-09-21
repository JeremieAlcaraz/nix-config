# Encrypted MimiMacro backup

Petunia backs up a verified, secret-free state bundle to the dedicated Restic repository:

```text
rclone:gdrive_capsule:mimimacro
```

Before every snapshot, `/opt/mimimacro/ops/prepare-backup.sh` briefly stops the Hub, exports and verifies `/var/lib/mimimacro-backup/source/mimimacro-state.tar.gz`, then restarts it. The bundle includes recipes, bindings, history, runs, archive and consumer configuration. API and destination credentials are excluded and retain their separate recovery paths.

Schedule: daily at `05:10 UTC` with the shared timer jitter. Retention: seven daily snapshots.

The password is stored only in the SOPS-encrypted Petunia manifest and materialized to a temporary local file during setup. The shared encrypted rclone configuration installs the `gdrive_capsule` remote.

Certification requires:

1. successful encrypted snapshot;
2. full Restic repository integrity check;
3. restore into an isolated temporary directory;
4. successful state-bundle checksum verification;
5. active and enabled timer;
6. healthy MimiMacro runtime after backup and restore smoke.

## Certification du 2026-09-21

- repository : `rclone:gdrive_capsule:mimimacro` (`08de99c1f5`) ;
- snapshot : `8d073cd17cad` ;
- intégrité : 100 % des packs lus, aucune erreur ;
- restore : bundle restauré et vérifié par SHA-256 sous `/var/tmp` ;
- production : PID MimiMacro inchangé pendant le restore smoke ;
- timer : actif et enabled, quotidien à `05:10 UTC` avec jitter ;
- secrets : token API et credential MimiHome absents du snapshot.

# Twenty backup and restore

Gardenia is intentionally stopped. Its normal backup source is `/opt/daisy-apps/twenty/backup-source`, prepared transactionally by `prepare-backup-source.sh` from the PostgreSQL database and server-local storage before `twenty-restic-backup.timer` writes to `rclone:gdrive_capsule:twenty`.

Do not start CT126 merely to inspect or update this declaration. A restore/resume requires separate approval and must:

1. preserve the existing Podman volumes;
2. verify the selected Restic snapshot and PostgreSQL dump;
3. restore into staging paths first;
4. validate database import and server-local storage together;
5. keep the pinned Twenty image and existing Compose topology;
6. validate locally before changing `svc:twenty` or any public endpoint;
7. retain the old volumes and units as the rollback path.

Normal `just host-check gardenia` only validates the declaration and confirms that CT126 remains stopped.

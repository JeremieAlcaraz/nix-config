# Dashboard backup and restore

Homarr app data is backed up from `/opt/daisy-apps/dashboard/appdata` to `rclone:gdrive_capsule:dashboard` by `dashboard-restic-backup.timer` at 03:20 UTC plus jitter. Runtime `.env` files are excluded.

For restore, stop `dashboard.service`, restore into a temporary directory, verify the SQLite/appdata layout, replace only the reviewed appdata tree, restart the service, then run `just host-check freesia`. Keep the pinned image in `release.conf`; restoring data is not permission to change the runtime or image.

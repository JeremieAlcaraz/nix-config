# Garage backup and restore

Garage data is backed up from `/opt/daisy-apps/garage/data` to `rclone:gdrive_capsule:garage` by `garage-restic-backup.timer` at 01:20 UTC plus jitter.

## Restore boundary

Garage is foundational storage. Never restore over the live directory without explicit approval.

1. Validate the selected snapshot with `restic snapshots` and `restic check`.
2. Stop `garage.service`.
3. Restore into a temporary directory and verify the expected Garage data tree.
4. Replace the data directory only after review, then start Garage.
5. Run `just host-check lotus` and validate the S3 API plus bucket website endpoints from `docs/daisy/garage-endpoint-policy.md`.

The compatibility entrypoint is `just daisy-garage-restore`; it is dry-run by default and requires the explicit `apply` argument to overwrite data.

# Garage backup and restore

Garage data is backed up from `/opt/daisy-apps/garage/data` to `rclone:gdrive_capsule:garage` by `garage-restic-backup.timer` at 01:20 UTC plus jitter.

## Cache, progress and manual runs

The service uses the persistent mode-`0700` cache `/root/.cache/restic`. Current progress and the final summary are retained as mode-`0600` JSON artifacts under `/var/lib/garage-restic-backup/`.

```bash
just daisy-app-restic-status garage lotus
./hosts/daisy/scripts/app-restic-run.sh garage lotus 1800
```

The bounded runner follows an already-active backup instead of launching a duplicate. A timeout reports `timed_out_but_running`; the systemd service continues independently and must not be killed merely because the caller stopped waiting.

Applying the shared unit on Lotus remains an explicit runtime operation:

```bash
just daisy-app-restic-install garage lotus \
  /opt/daisy-apps/garage/data rclone:gdrive_capsule:garage \
  '*-*-* 01:20:00' apply
```

Do not apply while an existing Garage backup is active. Inspect it first with the status command.

## Restore boundary

Garage is foundational storage. Never restore over the live directory without explicit approval.

1. Validate the selected snapshot with `restic snapshots` and `restic check`.
2. Stop `garage.service`.
3. Restore into a temporary directory and verify the expected Garage data tree.
4. Replace the data directory only after review, then start Garage.
5. Run `just host-check lotus` and validate the S3 API plus bucket website endpoints from `docs/daisy/garage-endpoint-policy.md`.

The compatibility entrypoint is `just daisy-garage-restore`; it is dry-run by default and requires the explicit `apply` argument to overwrite data.

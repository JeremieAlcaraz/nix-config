# Garage backup and restore

Garage data is backed up from `/opt/daisy-apps/garage/data` to `rclone:gdrive_capsule:garage` by `garage-restic-backup.timer` at 01:20 UTC plus jitter.

## Cache, progress and manual runs

The service uses the persistent mode-`0700` cache `/root/.cache/restic`. Current progress and the final summary are retained as mode-`0600` JSON artifacts under `/var/lib/garage-restic-backup/`.

```bash
just daisy-app-restic-status garage lotus
./hosts/daisy/scripts/app-restic-run.sh garage lotus 1800
```

The bounded runner follows an already-active backup instead of launching a duplicate. A timeout reports `timed_out_but_running`; the systemd service continues independently and must not be killed merely because the caller stopped waiting.

A successful snapshot with failed retention is reported separately as `snapshot_succeeded_prune_failed`; systemd records exit code `4` without retrying the complete backup. Lock inspection is read-only by default:

```bash
just daisy-app-restic-locks garage lotus
```

Never run `restic unlock` automatically. The guarded unlock mode requires every repository lock to be a verified local stale candidate, no running Restic/rclone process, the exact diagnosed lock-ID set and the confirmation token emitted by the read-only diagnosis.

### Observation from MimiFit certification

On 2026-07-31, snapshot `de30958d` completed after approximately 29 minutes (1.313 GiB, host `lotus`, tags `garage,daisy`). The following prune failed while requesting an exclusive operation. A read-only diagnosis at 15:59 UTC found no running Restic/rclone process and two local shared locks: PID `184287` created at 15:06 UTC (recent, below the one-hour stale threshold) and PID `66332` created on 2026-07-19 (classified `stale_candidate`). Because the complete lock set was not yet eligible, no unlock was attempted.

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

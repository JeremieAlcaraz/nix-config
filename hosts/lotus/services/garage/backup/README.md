# Garage backup and restore

Garage data is backed up from `/opt/daisy-apps/garage/data` to `rclone:gdrive_capsule:garage` by `garage-restic-backup.timer` at 01:20 UTC plus jitter.

The `social-media-factory-assets` bucket is stored inside this same Garage data tree and therefore inherits the global snapshot, retention and restore workflow; it must not receive a separate Restic job. Its restore ordering is:

1. restore the complete Garage metadata and object data into a temporary directory;
2. validate and activate the restored Garage tree using the normal restore boundary below;
3. verify that `social-media-factory-app` has `RW` only on `social-media-factory-assets` and `R` only on `brand`;
4. render the local application credentials again instead of restoring a plaintext runtime file;
5. verify the thumbnail-worker grant/list and restart reconciliation;
6. run the separately approved synthetic S3 certification before application cutover.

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

### Live rollout validation — 2026-07-31

After explicit approval, both stale locks were removed through the guarded exact-set workflow and a second read-only diagnosis returned `lock_count=0` with no Restic/rclone process. Commit `40c9ed37` was then applied to Lotus.

The validation run completed successfully:

- snapshot: `b35fda06` (`b35fda06a8248fca2a5820551b26c7dc1b5f3f30725349a02c19342a30be2079`);
- 2,273 files and 1,409,790,527 bytes processed;
- 4,926,354 bytes added, 804,815 bytes packed;
- backup duration: 14.37 seconds using the persistent cache;
- prune completed successfully in the same service invocation;
- final status and progress artifacts were `0600`, owned by `root:root`;
- no locks or Restic/rclone processes remained after completion;
- the previous missing-cache warning did not recur.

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
5. Run `just host-check lotus` and validate the S3 API plus bucket website endpoints from `docs/reference/garage-endpoint-policy.md`.

The compatibility entrypoint is `just daisy-garage-restore`; it is dry-run by default and requires the explicit `apply` argument to overwrite data.

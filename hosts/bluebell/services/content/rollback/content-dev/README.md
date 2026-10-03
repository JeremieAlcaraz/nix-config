# Legacy `content-dev` rollback bundle

This directory preserves the previous Bluebell `content-dev.service` declaration as rollback evidence for the canonical [`content`](../..) workload.

## Status

- **Not an inventory workload.** The only active Bluebell workload is `services/content`.
- **Not an operational entrypoint.** Normal operations use `just content-runtime-*` and `just content-sync-*`.
- `content.service` is the canonical active runtime; the former `content-dev.service` unit is disabled.
- The bundle remains available only while issue #763 still requires a pre-cutover rollback boundary.

The files retain the former systemd, Process Compose, Air and Vite contract, including loopback-only listeners and the reconstructible Mutagen-backed tree under `/srv/j12zcontent/repo`. They must not be applied or enabled during ordinary convergence.

## Exceptional rollback

The guarded host rollback script may re-enable the already-installed legacy unit only after an explicit rollback decision. A reconstruction from this bundle, deletion of its data, or restart of runtime services requires separate approval and fresh validation.

After #763 certifies Git-backed editing, backup and restore, open a separate retention decision before deleting this archive. Do not treat removal from Git as authorization to remove units, caches or data from Bluebell.

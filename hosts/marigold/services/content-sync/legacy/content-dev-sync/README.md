# Legacy `content-dev-sync` profile

This directory preserves the historical J12Z Content mirror contract inside the canonical [`content-sync`](../..) workload.

## Status

- **Archived, not an inventory workload.** Marigold declares only `content-sync`.
- **No normal start/resume/apply recipes.** The canonical active profile is `../../mimicontent-live-mirror.json`.
- The historical source `~/code/j12zcontent`, session `j12z-content-bluebell`, state directories and LaunchAgent are retained as evidence only.
- Issue #800 certified `mimicontent-code-bluebell` as the sole active writer; historical sessions remain paused.

`live-mirror.json` records the exact former profile and exclusions. It may be validated offline, but must not be started, resumed, reset or terminated through normal repository recipes.

Exceptional recovery follows `../RECONCILIATION-800.md` and `docs/guides/live-mirror-migration.md`. It requires a separate approval and must never activate two writers against the same Bluebell Beta.

Permanent deletion is deferred until #763 completes and a reviewed retention decision confirms that this evidence is no longer needed.

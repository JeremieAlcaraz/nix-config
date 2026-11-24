# Hyacinth Hermes gateway backup and restore

Issue: `#673`

## Contract

Hyacinth sends an encrypted staging tree to:

```text
rclone:gdrive_crocus:hyacinth-hermes-runtime
```

Protected state, from the live `HERMES_HOME` (`/root/.hermes`):

- `state.db`, `kanban.db`, `verification_evidence.db`, `response_store.db` — SQLite databases, each copied through the SQLite online backup API for a consistent point-in-time copy;
- `config.yaml`, `SOUL.md`, `.env`, `auth.json`, `channel_directory.json`, `gateway_state.json`, `matrix_threads.json`, `skill-review-branches.json`, `plannotator-confirmations.json`;
- `cron/`, `memories/`, `pairing/`, `platforms/`, `sessions/`, `plannotator-sessions/`, `scripts/` (cron job scripts);
- `skills/` and `checkpoints/` (infra#901): `hermes-config` (Git) versions only the curated allowlist; agent-created skills, the curator ledger/usage and `.bundled_manifest` (which remembers deleted or edited built-ins) exist nowhere else. On restore, the `hermes-config` checkout only adds missing tracked files;
- `plugins/` and `hooks/` (infra#917): user plugins (including those installed from Git with their `.git`, which `hermes-config` does not copy) and gateway hooks. `__pycache__` is skipped and symbolic links there (e.g. `node_modules/.bin`) are counted in `skipped_symlinks` instead of failing the backup; elsewhere a symbolic link still fails it. `restore-runtime.sh` restores them with every other manifest entry; `restore-smoke.sh` reports their file counts;
- when present: `projects.db`, `shared-state.db`, `runs_idempotency.db`. SQLite files inside the directories above (e.g. `cron/executions.db`) also go through the online backup API.

Excluded state:

- `logs/`, `cache/`, `audio_cache/`, `image_cache/`, other regenerable caches;
- live/runtime files: `state/`, `runtime/`, `gateway/`, `kanban/` locks, `spawn-ledger.json` (live PIDs), `*.before-*` copies, one-off `state-snapshots/` and `plannotator-recovery/`;
- lock/PID files and SQLite WAL/SHM sidecar files.

## Migration from the retired Marigold-pull mechanism

This replaces the previous mechanism (`hosts/hyacinth/scripts/backup-state.sh`, retired under #673), which pulled runtime state over SSH from the CT and ran `restic backup` **from Marigold**, using credentials stored on Marigold. That mechanism silently stopped producing snapshots after 2026-05-28 once the companion macOS LaunchAgent was disabled, and the last real snapshot predated this migration by more than a month.

Hyacinth now backs up **natively on the production CT (CT136 since the infra#901 cutover)**, matching every other certified workload (Freesia, Fuchsia, Gardenia, Carnation, ...): the backup job runs on the same host as the live gateway it protects, with its own local Restic/rclone credentials.

## Consistency boundary

Unlike Matrix bridge hosts, no container pause is required. Every tracked database is copied through SQLite's own online backup API, which produces a consistent snapshot without stopping writers. The Hermes gateway process (`hermes-gateway.service`) is never paused, stopped or restarted by this backup job.

## Schedule and retention

- timer: `hermes-runtime-restic-backup.timer`;
- schedule: daily at `03:10`, with up to 10 minutes of jitter;
- retention: 7 daily, 8 weekly, 12 monthly snapshots;
- tags: `hyacinth`, `hermes-gateway`, `crocus`;
- Restic host: `hyacinth`.

## Secrets

- shared OAuth remote: `rclone.gdrive_crocus` in encrypted `secrets/common.yaml`;
- repository password: 1Password `op://Personal/hermes-runtime-restic-password/password`, single source (infra#902; rotated 2026-11-17, old key removed from the repository). `setup-backup.sh apply hyacinth` reads it with `op read` inside the authenticated 1Password tmux session;
- runtime rclone config and Restic password are installed mode `0600`.

This secret is distinct from `hosts/hyacinth/secrets/hyacinth.yaml.example`, which documents the Hermes runtime's own operational credentials (Clover API key, `.env`, `auth.json`), not the backup job's Restic repository password.

## Offline dry-runs

```bash
hosts/hyacinth/scripts/setup-backup.sh dry-run
hosts/hyacinth/scripts/restore-smoke.sh dry-run
```

Neither command opens SSH or decrypts secrets in dry-run mode.

## Runtime boundaries

Setup installs packages and units, enables the timer for future boots and leaves it inactive:

```bash
hosts/hyacinth/scripts/setup-backup.sh apply hyacinth
```

The first real snapshot remains a separate reviewed operation:

```bash
tailscale ssh root@hyacinth 'systemctl start hermes-runtime-restic-backup.service'
```

After snapshot verification and isolated restore proof:

```bash
tailscale ssh root@hyacinth 'systemctl start hermes-runtime-restic-backup.timer'
```

## Isolated restore smoke

```bash
hosts/hyacinth/scripts/restore-smoke.sh apply hyacinth
```

The restore stays under `/var/tmp/hyacinth-restore-smoke.*`. It verifies every manifest hash, SQLite integrity for all four databases, and the presence of `auth.json`, `.env`, `config.yaml`, `SOUL.md`, `sessions/` and `memories/`. It never loads the restored copy into a running Hermes process and never touches the live `HERMES_HOME`.

## Production restore

Production restore remains a separate maintenance operation:

1. select and verify the exact snapshot;
2. restore into an isolated directory;
3. validate SQLite integrity and file hashes;
4. stop `hermes-gateway.service`;
5. preserve current runtime state for rollback;
6. restore files with the recorded UID/GID/mode metadata into `/root/.hermes`;
7. restart `hermes-gateway.service`;
8. verify gateway health and channel connectivity without generating test traffic where avoidable.

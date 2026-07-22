# Runbook — hyacinth

## Inspect

```bash
ssh crocus 'pct exec 113 -- pgrep -af "hermes_cli.main gateway"; pct exec 113 -- tailscale status --self'
just hyacinth-check
```

## Apply declared state

Run from `marigold` in the infra repo:

```bash
just hyacinth-apply
```

The apply flow:

1. ensures CT `113` exists, provisioning via `pve-ct-provider` only if absent;
2. applies `hosts/hyacinth/services/hermes-gateway/hermes-clover-provider.json` to the local Hermes runtime config and `.env`, retrieving the runtime-only Clover API key from CT `115`;
3. migrates mutable runtime state into `/root/.local/state/hermes-runtime` if needed;
4. syncs runtime auth/config/secrets from `~/code/agents/harness/hermes-runtime` to `/root/.local/state/hermes-runtime` on the CT, excluding Git-managed skills and CT-owned state;
5. syncs source `~/code/hermes-agent` to `/root/c/hermes-agent` on the CT;
6. ensures `/root/c/agents` is a real Git checkout of `jeremiealcaraz/agents` for versioned skills;
7. configures repo-scoped SSH deploy-key access from `hyacinth` to Gitea for that checkout;
8. ensures Plannotator annotation roots exist (`/root/c/workspaces` and `/root/.local/state/hermes-runtime/plannotator-inputs`);
9. configures account-level Gitea SSH access for `/root/c/workspaces` through a dedicated workspace key;
10. links `/root/.local/state/hermes-runtime/skills` to `/root/c/agents/harness/hermes-runtime/skills`;
11. builds and installs the Plannotator CLI from `~/code/plannotator` to `/usr/local/bin/plannotator` unless `HYACINTH_INSTALL_PLANNOTATOR=0` is set;
12. installs `hosts/hyacinth/services/hermes-gateway/systemd/hermes-gateway.service`;
13. ensures the Python venv exists and can import Hermes;
14. stops any unmanaged `hermes_cli.main gateway run` process;
15. enables and restarts `hermes-gateway.service` when `HYACINTH_RESTART=1` is set.

## Sync runtime and source

```bash
just hyacinth-sync-dry-run
just hyacinth-sync
```

The sync copies runtime auth/config/secrets from `marigold` to `/root/.local/state/hermes-runtime`, and separately copies the Hermes source checkout from `~/code/hermes-agent` to `/root/c/hermes-agent`. Generated local state such as logs, backups, venvs, node modules and macOS metadata is excluded.

Secrets are copied to the CT runtime path but never committed to this repo. Skills are excluded from runtime sync; versioned skills are managed through the `/root/c/agents` Git checkout.

Configure or refresh Gitea SSH access for the agents checkout without changing runtime state:

```bash
just hyacinth-agents-git-access
```

This creates `/root/.ssh/hyacinth-hermes-agents-ed25519` on the CT if absent, adds the public key as a write deploy key on `jeremiealcaraz/agents`, pins the Gitea host key in `/root/.ssh/known_hosts`, and verifies `git fetch --dry-run origin`.

Configure or refresh account-level Gitea SSH access for user project workspaces:

```bash
just hyacinth-workspaces-git-access
```

This creates `/root/.ssh/hyacinth-hermes-workspaces-ed25519` on the CT if absent, registers its public key as a Gitea account SSH key, and writes an SSH host alias:

```txt
host.tailnet.example
```

Use that alias when cloning user repos under `/root/c/workspaces`, for example:

```bash
cd /root/c/workspaces
git clone gitea@host.tailnet.example:jeremiealcaraz/my-repo.git
```

The workspace key is broad user-repo access by design. Revoke it from Gitea user SSH keys and remove `/root/.ssh/hyacinth-hermes-workspaces-ed25519*` from the CT if the runner should no longer access user project repos.

## Current Git-native skills layout

| Path | Current role | Git status on CT | Notes |
| --- | --- | --- | --- |
| `/root/c/agents` | Git checkout of `jeremiealcaraz/agents` | Git-managed | Holds versioned Hermes skills and allows CT-side skill edits to appear in `git diff`. |
| `/root/c/agents/harness/hermes-runtime/skills` | Versioned skills tree | Git-managed | Contains curated/versioned skills, including `plannotator-telegram` and `software-development/test-driven-development`. |
| `/root/.local/state/hermes-runtime` | Effective Hermes runtime (`HERMES_HOME`) | Not a Git checkout | Contains config/secrets, runtime DB/state, sessions, memories, logs/caches. |
| `/root/.local/state/hermes-runtime/skills` | Effective skill load path | Symlink to Git checkout | Points to `/root/c/agents/harness/hermes-runtime/skills`. |
| `/root/c/hermes-agent` | Synced Hermes source used as service working directory | Not a Git checkout | Synced from marigold with `.git/`, `venv/`, and `node_modules/` excluded. |
| `/root/c/workspaces` | User-owned project workspace root | Git repos cloned on demand | Intended location for books/docs/code projects Hermes works on; Plannotator allows this root instead of all `/root/c`. |
| `/root/.local/state/hermes-runtime/plannotator-inputs` | Plannotator input staging root | Runtime state | Temporary/generated markdown inputs for Telegram or agent-prepared annotation sessions. |

Effective service settings:

```txt
WorkingDirectory=/root/c/hermes-agent
HERMES_HOME=/root/.local/state/hermes-runtime
ExecStart=/root/c/hermes-agent/venv/bin/python -m hermes_cli.main gateway run --replace
EnvironmentFile=-/root/.local/state/hermes-runtime/.env
```

Sync overwrite protection:

- `hosts/hyacinth/services/hermes-gateway/hermes-runtime.exclude` protects CT-owned runtime state (`state.db*`, `memories/`, `sessions/`, selected lock/runtime files) from marigold sync.
- `skills/` is excluded from runtime sync so CT-side skill edits are no longer overwritten by `just hyacinth-sync`.
- `sync-runtime.sh` still removes `.git/` from the Hermes source deploy, so `/root/c/hermes-agent` is runtime source only; skill commits belong in `/root/c/agents`.
- `ensure-agents-checkout.sh` refuses to replace `/root/c/agents` when that checkout is dirty. If `hyacinth-apply` fails with a dirty checkout, inspect and resolve the skill diff first (`git diff`, then commit/push/stash intentionally) before re-running apply.
- `ensure-agents-checkout.sh` also refuses to replace a clean checkout that is not on `main` or whose `HEAD` has local commits/diverged from `origin/main`. A plain behind-`origin/main` checkout is replaceable. This protects live Hermes skill review branches that are already pushed but not yet merged. To intentionally discard/replace such a branch, set `HYACINTH_REPLACE_AGENTS_BRANCH=1` for that apply.
- Gitea access uses a repo-scoped deploy key stored only on `hyacinth`; credential material is not committed to Git. The key is suitable for pushing review branches, but direct-to-main policy belongs to the Hermes review-first workflow.

## Plannotator CLI

Async callback design for the next Telegram/Plannotator iteration is documented in [`plannotator-async-callback-design.md`](plannotator-async-callback-design.md). The current wrapper remains synchronous until `infra#384` and `infra#385` implement that contract.

Rebuild and install only the Plannotator binary:

```bash
just hyacinth-plannotator-install
```

Install or update only the Hermes-facing wrapper:

```bash
just hyacinth-plannotator-wrapper-install
```

The installer cross-compiles the Plannotator hook server with Bun for Linux x64, copies it into CT113, and writes build metadata to:

```txt
/usr/local/share/plannotator/build-info
```

Smoke-test the installed CLI and wrapper:

```bash
ssh crocus 'pct exec 113 -- plannotator --help'
ssh crocus 'pct exec 113 -- plannotator annotate --help'
ssh crocus 'pct exec 113 -- hermes-plannotator-annotate --help'
```

For a non-interactive startup smoke test, use a short timeout because Plannotator waits for browser feedback:

```bash
ssh crocus 'pct exec 113 -- sh -lc '\''
  echo "# Plannotator smoke" > /tmp/plannotator-smoke.md
  PLANNOTATOR_REMOTE=1 PLANNOTATOR_PORT=19432 PLANNOTATOR_SKIP_BROWSER_OPEN=1 \
    timeout 5s plannotator annotate --json --gate /tmp/plannotator-smoke.md || true
'\'''
```

For the Hermes wrapper, run it from the CT and open the reported URL from any Tailscale-connected browser:

```bash
ssh root@hyacinth 'sh -lc '\''
  mkdir -p /tmp/hermes-plannotator
  echo "# Wrapper smoke" > /tmp/hermes-plannotator/wrapper-smoke.md
  hermes-plannotator-annotate /tmp/hermes-plannotator/wrapper-smoke.md
'\'''
```

The stable URL to share is:

```txt
https://host.tailnet.example/
```

The wrapper keeps stdout reserved for a single final JSON object and prints progress/URL information to stderr.

### Annotation root restrictions

The wrapper accepts HTTP(S) URLs directly. Local files and folders must resolve through `realpath` under one of these default roots:

```txt
/root/c/workspaces
/root/.local/state/hermes-runtime/plannotator-inputs
```

If a local target is outside those roots, the wrapper refuses before starting Plannotator and emits JSON on stdout:

```json
{"url":"https://host.tailnet.example/","decision":"error","error":"target is outside allowed Plannotator annotation roots"}
```

This protects Hermes runtime secrets, SSH keys, `/etc`, `/root/c/hermes-agent`, and `/root/c/agents` from accidental annotation exposure. Symlinks are resolved before the allowlist check, so a link inside `/root/c/workspaces` that points outside the allowed roots is refused.

Override only for deliberate operator debugging:

```bash
HERMES_PLANNOTATOR_ALLOWED_ROOTS=/path/one:/path/two hermes-plannotator-annotate /path/one/file.md
```

### Remote session locking

The wrapper enforces the MVP invariant of one active Plannotator remote session at a time using a non-blocking `flock` on:

```txt
${HERMES_PLANNOTATOR_LOCK:-/run/lock/hermes-plannotator.lock}
```

If another annotation session is already active, a concurrent invocation refuses immediately and emits a JSON error on stdout:

```json
{"url":"https://host.tailnet.example/","decision":"error","error":"another Plannotator session is already running"}
```

It also prints a human-readable refusal line to stderr with the lock path. This is intentional: until callback URLs carry per-session routing, waiting in a queue would make Telegram UX ambiguous and risk stale feedback.

## Check

```bash
just hyacinth-check
```

Expected:

- CT `113` is running;
- Tailscale self identity responds;
- `/root/.local/state/hermes-runtime/{config.yaml,auth.json,.env}` exist on the CT;
- `/root/c/hermes-agent/pyproject.toml` and `/root/c/hermes-agent/venv/bin/python` exist on the CT;
- `CLOVER_API_KEY` is present in the CT `.env` and can call `https://host.tailnet.example/v1/models`;
- `hermes-gateway.service` is enabled and active;
- exactly one `hermes_cli.main gateway run --replace` process is present;
- `/usr/local/bin/plannotator` is available and supports `plannotator annotate`;
- `/usr/local/bin/hermes-plannotator-annotate` is available and reports the Tailscale URL;
- journald logs are readable.

## Back up live runtime state

Run from `marigold` in the infra repo. The backup source is the live CT runtime under `/root/.local/state/hermes-runtime`, not marigold's local Hermes checkout.

```bash
just hyacinth-backup-dry-run
just hyacinth-backup
just hyacinth-backup-check
just hyacinth-restore-smoke
```

Default repository:

```txt
rclone:gdrive_backup:hermes-hyacinth-runtime
```

Default password file:

```txt
~/code/agents/harness/hermes-runtime/.restic-password
```

Override with:

```bash
export HYACINTH_RESTIC_REPOSITORY='rclone:gdrive_backup:hermes-hyacinth-runtime'
export HYACINTH_RESTIC_PASSWORD_FILE='/path/to/restic-password'
```

Backed up runtime state:

- `state.db` via a consistent SQLite snapshot created inside the CT;
- `memories/`;
- `sessions/`;
- `cron/`;
- `.env`, `auth.json`, `config.yaml`, `SOUL.md`;
- gateway/channel/platform metadata when present (`channel_directory.json`, `gateway_state.json`, `matrix_threads.json`, `pairing/`, `platforms/`).

Not backed up by this Restic job:

- Hermes source code under `/root/c/hermes-agent`;
- versioned skill files under `/root/c/agents/harness/hermes-runtime/skills/`;
- logs, transient backup folders, caches, venvs, node modules, `.skills_prompt_snapshot.json`, and Restic password files.

This split is intentional. Runtime snapshots restore mutable Hermes state; Git restores versioned source/skills. When Git-native skills are enabled for the runner, a restored runtime snapshot must be combined with a fresh `agents` checkout (or branch) for skill content.

The backup intentionally includes secrets. On restore, tokens in `auth.json` may be expired if the snapshot is old; run `hermes status` and re-authenticate providers as needed.

Restore guidance for Git-native skill work:

1. Validate the latest mutable runtime snapshot with `just hyacinth-restore-smoke` before any real restore. This command restores into a temporary directory only; it does not recover the live runtime in place.
2. For an actual recovery, restore mutable runtime state with the dedicated full restore procedure once one exists.
3. Restore/version skills separately from Git (`jeremiealcaraz/agents`), not from Restic.
4. If Hermes patched a skill before a disaster and it was not committed/pushed, expect that skill patch to be absent from Restic; recover it from Git history/branches/PRs, not from the runtime snapshot.
5. Before implementing symlinks or bind mounts for Git-native skills, keep the Restic source list focused on mutable state so backups do not start capturing Git-managed worktrees.

Legacy marigold runtime backup status:

- `com.jeremiealcaraz.hermes-restic-backup` is retired and must stay unloaded from launchd;
- the old repository `rclone:gdrive_backup:hermes` is not the live gateway runtime backup source anymore;
- the old active LaunchAgent plist was moved to `~/Library/LaunchAgents/disabled/`;
- stale local marigold backup work/log files were moved under `~/Library/Application Support/hermes-retired-marigold-runtime/`;
- do not re-enable the marigold job unless the live runtime ownership model changes again.

Retention is not applied by default. To apply the declared retention policy after a backup:

```bash
HYACINTH_RESTIC_FORGET=1 just hyacinth-backup
```

## Logs

```bash
ssh crocus 'pct exec 113 -- journalctl -u hermes-gateway -n 100 --no-pager'
```

Follow logs:

```bash
ssh crocus 'pct exec 113 -- journalctl -u hermes-gateway -f'
```

## Restart

```bash
ssh crocus 'pct exec 113 -- systemctl restart hermes-gateway.service'
```

## Safety

- Do not rename to `iris`; that name is reserved by an existing Proxmox node / host.
- Do not perform Tailscale reset/re-auth in this task.
- Keep real Hermes secrets out of Git; use `sync-runtime.sh` from `marigold` to refresh them on the CT.

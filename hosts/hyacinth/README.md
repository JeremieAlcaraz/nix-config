# hyacinth

`hyacinth` is the flower name for CT `113` on `crocus`; its legacy name was `hermes-runner`.

## Why it exists

It runs Hermes Agent in gateway mode for remote messaging access.

## Naming note

`iris` is intentionally not used because it is already the name of a Proxmox node / host in the infra.

## Declarative model

`hyacinth` is a first-class LXC host under `hosts/hyacinth/`.

- CTID: `113`
- Current runtime hostname: `hyacinth`
- Legacy runtime hostname: `hermes-runner`
- Provider: `pve-ct-provider`
- Proxmox node: `crocus`
- Lifecycle: `lab`
- Runtime service: `hermes-gateway.service`

The Hermes source/runtime split is mirrored from `marigold`:

```txt
~/code/hermes-agent                    # source checkout
~/code/agents/harness/hermes-runtime   # runtime/config/secrets
```

The Clover/Codex provider integration is declared in:

```txt
hosts/hyacinth/hermes-clover-provider.json
```

`hosts/hyacinth/scripts/configure-clover-provider.sh` reads that declaration, retrieves the runtime-only CLIProxyAPI key from `clover` (`/etc/cliproxyapi/config.yaml`), writes `CLOVER_API_KEY` into the local Hermes `.env`, and patches the local Hermes `config.yaml` to use the `clover` custom provider. Secrets remain outside Git.

`hosts/hyacinth/scripts/sync-runtime.sh` copies the split layout to the CT under:

```txt
/root/c/hermes-agent
/root/c/agents/harness/hermes-runtime
/root/c/agents/harness/hermes -> hermes-runtime  # compatibility symlink
```

Current layout audit before Git-native skills:

- `/root/c/agents` is **not** a Git checkout today; it is a parent directory for the synced runtime tree.
- `/root/c/agents/harness/hermes-runtime` is **not** a Git checkout; it is the effective Hermes runtime directory.
- `/root/c/hermes-agent` is **not** a Git checkout on the CT either; source is synced from marigold with `.git/`, `venv/`, and `node_modules/` excluded.
- `hermes-gateway.service` sets `HERMES_HOME=/root/c/agents/harness/hermes-runtime` and `WorkingDirectory=/root/c/hermes-agent`.
- Skills are currently loaded from `$HERMES_HOME/skills`, for example `/root/c/agents/harness/hermes-runtime/skills/plannotator-telegram/SKILL.md`.
- `just hyacinth-sync` stages runtime content from `~/code/agents/harness/hermes-runtime` and deploys it over `/root/c/agents/harness/hermes-runtime`. Runtime state such as `state.db`, `memories/`, and `sessions/` is excluded, but `skills/` is currently in sync scope and can overwrite CT-side skill edits.

The runtime sync intentionally includes auth/config/secrets from the local Hermes runtime, but those values are never committed to this repo.

## Commands

```bash
cd ~/code/infra

# Create CT113 if absent via pve-ct-provider, sync runtime, install systemd unit, start service if absent
just hyacinth-apply

# Apply and intentionally restart the gateway after reviewing interruption impact
HYACINTH_RESTART=1 just hyacinth-apply

# Sync Hermes runtime/auth/config and source from marigold
just hyacinth-sync

# Preview runtime/source sync
just hyacinth-sync-dry-run

# Check CT, Tailscale, service, process and Plannotator CLI
just hyacinth-check

# Rebuild and install the Plannotator CLI only
just hyacinth-plannotator-install

# Install/update the Hermes-facing Plannotator wrapper only
just hyacinth-plannotator-wrapper-install

# Preview live runtime backup sources without creating a Restic snapshot
just hyacinth-backup-dry-run

# Back up live Hermes runtime state from the CT to Restic
just hyacinth-backup

# List live runtime Restic snapshots
just hyacinth-backup-check

# Restore latest snapshot to a temporary directory and verify key files/state.db
just hyacinth-restore-smoke
```

## Plannotator CLI

`hyacinth` also carries an infra-managed Plannotator CLI for Telegram-driven annotation sessions. The installer builds the Plannotator checkout on `marigold` as a Linux Bun executable and copies it into the CT:

```txt
/usr/local/bin/plannotator
/usr/local/share/plannotator/build-info
```

Default source checkout on `marigold`:

```txt
~/code/plannotator
```

Reinstall just this binary with:

```bash
cd ~/code/infra
just hyacinth-plannotator-install
```

`just hyacinth-apply` also installs it by default. Set `HYACINTH_INSTALL_PLANNOTATOR=0` to skip this during an apply, or `HYACINTH_PLANNOTATOR_SKIP_UI_BUILD=1` to reuse existing Plannotator UI build artifacts during the binary build.

Hermes should call the wrapper, not the raw CLI:

```bash
hermes-plannotator-annotate <file.md | file.txt | file.html | https://... | folder/>
```

The wrapper prints the stable URL to stderr for Telegram sharing:

```txt
https://host.tailnet.example/
```

and emits one JSON object on stdout after the user approves, closes, or submits annotations. It sets `PLANNOTATOR_REMOTE=1`, `PLANNOTATOR_PORT=19432`, and `PLANNOTATOR_SKIP_BROWSER_OPEN=1` internally.

## Hermes runtime auth/model notes

The systemd unit pins:

```txt
HERMES_HOME=/root/c/agents/harness/hermes-runtime
```

so gateway auth/config comes from the synced Hermes harness, not `/root/.hermes`.
Hermes gateway/cron Codex traffic should use Clover by default. `just hyacinth-apply` applies `hosts/hyacinth/hermes-clover-provider.json` before syncing runtime state, so `model.provider` and Codex-oriented auxiliary providers are routed through the `clover` custom provider (`https://host.tailnet.example/v1`) with `CLOVER_API_KEY` from runtime state. Re-enable MiniMax later by restoring the MiniMax credentials and setting selected auxiliary providers back to `auto` or `minimax` when desired.

Runtime state (`memories/`, `sessions/`, `state.db`) is owned by `hyacinth` after migration from the previous `/root/.local/state/hermes-harness` runtime and is excluded from marigold syncs.

Live runtime backups are created from the CT, not from marigold's local Hermes checkout. The default Restic repository is:

```txt
rclone:gdrive_backup:hermes-hyacinth-runtime
```

The previous marigold launchd backup `com.jeremiealcaraz.hermes-restic-backup` targeting `rclone:gdrive_backup:hermes` is retired. It must not be treated as the live Hermes runtime backup anymore.

### Backup boundary for Git-native skills

Restic/rclone backs up **mutable runtime state** only. Git must remain the source of truth for versioned skills and source code.

Backed up by `just hyacinth-backup` from the live CT runtime:

- `state.db`, copied through a consistent SQLite backup inside the CT;
- `memories/`, `sessions/`, `cron/`;
- runtime config/secrets: `.env`, `auth.json`, `config.yaml`, `SOUL.md`;
- gateway/channel/platform metadata such as `channel_directory.json`, `gateway_state.json`, `matrix_threads.json`, `pairing/`, `platforms/` when present.

Intentionally **not** backed up as runtime state:

- `/root/c/hermes-agent` source checkout;
- `/root/c/agents/harness/hermes-runtime/skills/` versioned skill files;
- logs, transient backups, caches, virtualenvs, node modules, `.skills_prompt_snapshot.json`, and Restic password material.

This boundary is important for the planned Git-native skill workflow: if Hermes creates or patches a skill, that change should be preserved with `git diff`/commit/push in the `agents` checkout, not by relying on the Restic runtime snapshot. Conversely, restoring a Restic snapshot should recover conversation/auth/runtime state without overwriting Git-managed skills.

The backup includes runtime secrets such as `.env` and `auth.json`; restore may still require re-authentication if provider refresh tokens have expired or been revoked.

## Safety

- Do not rename Proxmox/OS/Tailscale here; #207 owns safe rename flows.
- Do not run `tailscale up --reset`.
- Do not commit Hermes `.env`, `auth.json`, or `config.yaml` values.
- If the unmanaged gateway process is still running, `apply.sh` stops it before starting the systemd-managed service.
- `apply.sh` does not restart an already active `hermes-gateway.service` unless `HYACINTH_RESTART=1` is set.

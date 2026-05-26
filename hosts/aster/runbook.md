# Runbook — aster

`aster` is CT `112`, currently named `ai-lxc`, used as a long-lived Tailscale worker with ephemeral per-task workspaces.

## Inspect

```bash
ssh crocus 'pct status 112; pct exec 112 -- tailscale status --self'
hosts/aster/scripts/check.sh
```

The check is read-only. It verifies the current worker baseline and pi-worker prerequisites.

## Required baseline

- CT is running.
- Tailscale self identity is available.
- Chromium is installed.
- Xvfb is installed.
- Neovim is installed.
- tmux is installed.
- Python is installed.
- git is installed.
- ripgrep / `rg` is installed.
- Node.js is installed.
- npm is installed.
- rsync is installed.
- curl is installed.
- tar/unzip are installed.

## Bootstrap prerequisites

Run from the infra repo on `marigold`:

```bash
hosts/aster/scripts/bootstrap-prereqs.sh
```

The script is idempotent. It only installs the baseline packages needed before pi itself is installed. It does not install pi, sync `~/code/agents`, configure secrets, rename the host, or add production services.

## Task lifecycle model

For long pi tasks launched from `marigold`:

1. Create a unique task workspace on `aster`.
2. Copy only the required task context.
3. Inject scoped secrets if required.
4. Run pi to completion.
5. Collect artifacts/logs/results back to `marigold`.
6. Remove the task workspace and temporary task secrets.

`aster` remains long-lived; task workspaces do not.

## Safety

- Do not run production services here by default.
- Do not commit secrets or collect them as artifacts.
- Do not sync all of `marigold:~/code/agents` on every task launch; sync explicitly at bootstrap/update time.
- Prefer Tailscale/MagicDNS over Avahi/mDNS.

## Avahi/mDNS

Avahi is currently present but not required. If no workflow needs `.local` discovery, remove or disable it in a dedicated cleanup task rather than as part of the pi prerequisite bootstrap.

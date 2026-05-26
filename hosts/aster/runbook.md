# Runbook — aster

`aster` is CT `112`, currently named `ai-lxc`, used as a long-lived Tailscale worker with ephemeral per-task workspaces.

## Inspect

```bash
ssh crocus 'pct status 112; pct exec 112 -- tailscale status --self'
hosts/aster/scripts/check.sh
```

The check is read-only. It verifies the current baseline and reports missing future pi prerequisites as warnings.

## Required baseline for this stage

- CT is running.
- Tailscale self identity is available.
- Chromium is installed.
- Xvfb is installed.
- Neovim is installed.
- tmux is installed.
- Python is installed.

## Future pi baseline

Tracked by #218 and later issues:

- git
- ripgrep / `rg`
- Node.js
- npm
- rsync
- curl
- tar/unzip
- pi installed from a release produced by `marigold:~/code/pi-mono/`
- runtime/config/skills/extensions synchronized from `marigold:~/code/agents/`

These are documented here but should not fail the #202 check yet.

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

Avahi is currently present but not required. If no workflow needs `.local` discovery, remove or disable it in a dedicated cleanup task rather than as part of #202.

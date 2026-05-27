# hyacinth

`hyacinth` is the target flower name for CT `113`, currently named `hermes-runner` on `crocus`.

## Why it exists

It runs Hermes Agent in gateway mode for remote messaging access.

## Naming note

`iris` is intentionally not used because it is already the name of a Proxmox node / host in the infra.

## Declarative model

`hyacinth` is a first-class LXC host under `hosts/hyacinth/`.

- CTID: `113`
- Current runtime hostname: `hermes-runner`
- Target flower hostname: `hyacinth`
- Provider: `pve-ct-provider`
- Proxmox node: `crocus`
- Lifecycle: `lab`
- Runtime service: `hermes-gateway.service`

The Hermes harness source of truth remains on `marigold`:

```txt
~/code/agents/harness/hermes
```

`hosts/hyacinth/scripts/sync-runtime.sh` copies that harness to the CT under:

```txt
/root/c/agents/harness/hermes
```

The sync intentionally includes runtime auth/config/secrets from the local Hermes harness, but those values are never committed to this repo.

## Commands

```bash
cd ~/code/infra

# Create CT113 if absent via pve-ct-provider, sync runtime, install systemd unit, start service if absent
just hyacinth-apply

# Apply and intentionally restart the gateway after reviewing interruption impact
HYACINTH_RESTART=1 just hyacinth-apply

# Sync Hermes runtime/auth/config from marigold only
just hyacinth-sync

# Preview runtime sync
just hyacinth-sync-dry-run

# Check CT, Tailscale, service and process
just hyacinth-check
```

## Hermes runtime auth/model notes

The systemd unit pins:

```txt
HERMES_HOME=/root/c/agents/harness/hermes
```

so gateway auth/config comes from the synced Hermes harness, not `/root/.hermes`.
Keep auxiliary tasks on Codex while MiniMax is inactive by setting `auxiliary.*.provider` to `openai-codex` with an empty model in the runtime `config.yaml`; Hermes will use its Codex auxiliary default. Re-enable MiniMax later by restoring the MiniMax credentials and setting selected auxiliary providers back to `auto` or `minimax`.

Runtime state (`memories/`, `sessions/`, `state.db`) is owned by `hyacinth` after migration from the previous `/root/.local/state/hermes-harness` runtime and is excluded from marigold syncs.

## Safety

- Do not rename Proxmox/OS/Tailscale here; #207 owns safe rename flows.
- Do not run `tailscale up --reset`.
- Do not commit Hermes `.env`, `auth.json`, or `config.yaml` values.
- If the unmanaged gateway process is still running, `apply.sh` stops it before starting the systemd-managed service.
- `apply.sh` does not restart an already active `hermes-gateway.service` unless `HYACINTH_RESTART=1` is set.

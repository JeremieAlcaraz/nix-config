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

# Create CT113 if absent via pve-ct-provider, sync runtime, install systemd unit, start service
just hyacinth-apply

# Sync Hermes runtime/auth/config from marigold only
just hyacinth-sync

# Preview runtime sync
just hyacinth-sync-dry-run

# Check CT, Tailscale, service and process
just hyacinth-check
```

## Safety

- Do not rename Proxmox/OS/Tailscale here; #207 owns safe rename flows.
- Do not run `tailscale up --reset`.
- Do not commit Hermes `.env`, `auth.json`, or `config.yaml` values.
- If the unmanaged gateway process is still running, `apply.sh` stops it before starting the systemd-managed service.

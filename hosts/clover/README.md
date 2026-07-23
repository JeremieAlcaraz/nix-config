# clover

`clover` is the flower name for CT `115` on `crocus`; its legacy name was `cliproxy-codex`.

## Why it exists

It runs CLIProxyAPI for Codex access and is exposed inside the tailnet through Tailscale Serve.

## Declarative model

- CTID: `115`
- Current runtime hostname: `clover`
- Legacy runtime hostname: `cliproxy-codex`
- Provider: `pve-ct-provider`
- Proxmox node: `crocus`
- Lifecycle: `production`
- Runtime service: `cliproxyapi-codex.service`
- Tailnet URL: `https://host.tailnet.example`
- Local upstream: `http://127.0.0.1:9768`

## Runtime paths

- Binary: `/usr/local/bin/cliproxyapi`
- Config: `/etc/cliproxyapi/config.yaml`
- Auth state: `/var/lib/cliproxyapi/auth/`
- Logs: `/var/lib/cliproxyapi/auth/logs/`

The real config and auth state contain secrets and are not committed. Use `cliproxyapi.config.example.yml` as the documented shape only. The encrypted backup contract under `services/cliproxyapi/backup/` protects the config and non-log auth state without exposing their contents.

## Commands

```bash
cd ~/code/infra

# Create CT115 if absent via pve-ct-provider
just clover-provision

# Install unit, restart service, re-apply Tailscale Serve
just clover-apply

# Check service, port, Tailscale Serve and HTTPS endpoint
just clover-check

# Offline backup convergence and restore plans
just clover-backup-setup
just clover-backup-restore-smoke
```

## Safety

- Do not rename Proxmox/OS/Tailscale here; #207 owns safe rename flows.
- Do not reset or re-auth Tailscale.
- Do not commit `/etc/cliproxyapi/config.yaml` or `/var/lib/cliproxyapi/auth/`.
- `apply.sh` intentionally expects real runtime config/auth to already exist or to be restored separately.
- Backup setup is a separate approval boundary and never invokes `clover-apply`, restarts CLIProxyAPI or mutates Tailscale Serve.

## Backup status

The active repository is `rclone:gdrive_crocus:clover-cliproxyapi`, with 7 daily snapshots. Snapshots `50b37b61` and `cb8ee13a` completed successfully, the repository passed a full data check, and an isolated restore validated every manifest hash plus the config/auth structure. The daily timer is active; `backup.configured` is now truthfully `true` under #629.

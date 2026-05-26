# clover

`clover` is the target flower name for CT `115`, currently named `cliproxy-codex` on `crocus`.

## Why it exists

It runs CLIProxyAPI for Codex access and is exposed inside the tailnet through Tailscale Serve.

## Declarative model

- CTID: `115`
- Current runtime hostname: `cliproxy-codex`
- Target flower hostname: `clover`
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

The real config and auth state contain secrets and are not committed. Use `cliproxyapi.config.example.yml` as the documented shape only.

## Commands

```bash
cd ~/code/infra

# Create CT115 if absent via pve-ct-provider
just clover-provision

# Install unit, restart service, re-apply Tailscale Serve
just clover-apply

# Check service, port, Tailscale Serve and HTTPS endpoint
just clover-check
```

## Safety

- Do not rename Proxmox/OS/Tailscale here; #207 owns safe rename flows.
- Do not reset or re-auth Tailscale.
- Do not commit `/etc/cliproxyapi/config.yaml` or `/var/lib/cliproxyapi/auth/`.
- `apply.sh` intentionally expects real runtime config/auth to already exist or to be restored separately.

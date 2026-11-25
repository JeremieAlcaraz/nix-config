# clover

`clover` is the flower name for CT `115` on `crocus`; its legacy name was `cliproxy-codex`.

## Why it exists

It runs CLIProxyAPI for Codex and Claude access and is exposed inside the tailnet through Tailscale Serve.
All consumers share the single client key stored in 1Password as `op://agents/clover-api-key/credential`
(previously in `Personal`; renamed from `clover-openai-api-key` on 2026-11-16). The service name keeps its historical `-codex` suffix.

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
- Deployed CLIProxyAPI: `8.0.29`, commit `5fc580b1` (verified 2026-10-14)
- Source fork: `https://host.tailnet.example/jeremiealcaraz/cliproxyapi`
- Pinned release/provenance: `services/cliproxyapi/release.json`

Clover runs an immutable binary, not a Git checkout or an automatic `git pull`.
The current official upstream artifact is built at the exact commit published in
the private fork. Future fork patches require a fork-built artifact and a separately
reviewed delivery; upstream updates are never installed automatically.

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

# Offline pinned binary delivery plan; status reads the completed receipt
just clover-upgrade
just clover-upgrade status
just clover-upgrade-test
```

## Safety

- Do not rename Proxmox/OS/Tailscale here; #207 owns safe rename flows.
- Do not reset or re-auth Tailscale.
- Do not commit `/etc/cliproxyapi/config.yaml` or `/var/lib/cliproxyapi/auth/`.
- `apply.sh` intentionally expects real runtime config/auth to already exist or to be restored separately.
- Backup setup is a separate approval boundary and never invokes `clover-apply`, restarts CLIProxyAPI or mutates Tailscale Serve.

## Backup status

The active repository is `rclone:gdrive_crocus:clover-cliproxyapi`, with 7 daily snapshots. Snapshots `50b37b61` and `cb8ee13a` completed successfully, the repository passed a full data check, and an isolated restore validated every manifest hash plus the config/auth structure. The daily timer is active; `backup.configured` is now truthfully `true` under #629.

The 2026-10-14 upgrade additionally created the stopped-writer Restic snapshot
`e623fd4fcd6a65c61772446b23fb2f0de7af79dbe0e6d66005ea15c223e156b4` without prune,
restored that exact snapshot in isolation, verified manifest/config/auth hashes,
and probed v8 against a private auth/config copy before swapping the production
binary. HTTPS, authenticated model listing and a synthetic `gpt-6-luna` Responses
request passed. The timer resumed only after postflight; isolated secret copies
were removed. Config bytes were unchanged and permissions tightened to `0600`.

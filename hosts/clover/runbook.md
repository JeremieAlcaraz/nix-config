# Runbook — clover

## Inspect

```bash
ssh crocus 'pct exec 115 -- systemctl is-active cliproxyapi-codex; pct exec 115 -- tailscale serve status'
just clover-check
```

## Apply declared state

Run from `marigold` in the infra repo:

```bash
just clover-apply
```

The apply flow:

1. ensures CT `115` exists, provisioning via `pve-ct-provider` only if absent;
2. verifies `/usr/local/bin/cliproxyapi`, `/etc/cliproxyapi/config.yaml`, and `/var/lib/cliproxyapi/auth/` exist;
3. installs `hosts/clover/services/cliproxyapi/systemd/cliproxyapi-codex.service`;
4. enables and restarts the service;
5. re-applies Tailscale Serve:

```bash
tailscale serve --yes --bg --https=443 http://127.0.0.1:9768
```

## Runtime paths

- Config: `/etc/cliproxyapi/config.yaml` — contains sensitive values, do not commit.
- Auth dir: `/var/lib/cliproxyapi/auth/` — contains provider auth state and logs.
- Config example: `hosts/clover/services/cliproxyapi/cliproxyapi.config.example.yml`.

## Encrypted backup

The declared contract lives in `services/cliproxyapi/backup/` and targets:

```text
rclone:gdrive_crocus:clover-cliproxyapi
```

It stages `/etc/cliproxyapi/config.yaml` and non-log files from `/var/lib/cliproxyapi/auth/`, validates JSON auth state and excludes `auth/logs/`.

Offline plans:

```bash
just clover-backup-setup
just clover-backup-restore-smoke
```

Runtime installation, first snapshot, isolated restore and timer activation remain separate approval boundaries. `backup.configured` is `true` after snapshots `50b37b61` and `cb8ee13a`, a full Restic data check, isolated manifest/config/auth validation, cleanup proof and timer activation.

## Check

```bash
just clover-check
```

Expected:

- CT `115` is running;
- Tailscale self identity responds;
- `cliproxyapi-codex.service` is enabled and active;
- `/usr/local/bin/cliproxyapi` exists;
- local upstream `http://127.0.0.1:9768/` returns `CLI Proxy API Server`;
- `tailscale serve status --json` points `/` to `http://127.0.0.1:9768`;
- `https://host.tailnet.example/` returns HTTP 200 from `marigold`.

## Logs

```bash
ssh crocus 'pct exec 115 -- journalctl -u cliproxyapi-codex -n 100 --no-pager'
ssh crocus 'pct exec 115 -- tail -n 100 /var/lib/cliproxyapi/auth/logs/main.log'
```

## Restart

```bash
ssh crocus 'pct exec 115 -- systemctl restart cliproxyapi-codex.service'
```

## Reconstructing after CT loss

1. Recreate CT with `just clover-provision`.
2. Restore `/usr/local/bin/cliproxyapi` from the chosen CLIProxyAPI release.
3. Restore real `/etc/cliproxyapi/config.yaml` and `/var/lib/cliproxyapi/auth/` from the verified `clover-cliproxyapi` Restic snapshot, or re-auth manually if no valid snapshot exists.
4. Run `just clover-apply`.
5. Run `just clover-check`.

The repo intentionally does not contain real API keys, remote-management secrets, or provider auth state.

## Proxmox lifecycle policy

Clover uses `onboot: true` and `protection: true`. After a Crocus reboot, CLIProxyAPI may become active before Tailscale Serve or upstream providers are reachable; the service must recover without a manual CT start. Lifecycle flag convergence does not restart the CT or `cliproxyapi-codex.service`.

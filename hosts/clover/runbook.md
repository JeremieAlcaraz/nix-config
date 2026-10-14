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

## Pinned binary delivery (2026-10-14)

Current version: **8.0.29**, commit `5fc580b1d72d87a7bcfe5cfb6f479c1aea5625b3`.
`services/cliproxyapi/release.json` links the private Gitea fork to the exact
upstream release artifact and its SHA-256. This deployment uses the official binary
because the fork has the identical source commit; it does not build on Clover,
configure an automatic updater, or deploy future fork edits implicitly.

```bash
just clover-upgrade                  # offline plan, no SSH
just clover-upgrade preflight        # read-only prerequisites, refuses completed operation
just clover-upgrade-test             # offline fixtures
just clover-upgrade status           # bounded, credential-free receipt
```

A **new explicitly approved** delivery uses `just clover-upgrade apply clover-v8.0.29`.
This exact operation is already complete; do not replay it. To prepare a future
release, review source/artifact pins and the version-specific worker/state path
first. The runner deliberately refuses an existing operation directory or old
binary drift, rather than overwriting a receipt or automatically retrying.

Sequence: verified download and old-binary preservation → pause timer/stop writer →
encrypted Restic snapshot without retention/prune → isolated restore and checksums →
private loopback candidate probe → atomic binary replacement → public HTTPS and
authenticated API postflight → `just clover-upgrade finish clover-v8.0.29`.
Finish is only appropriate after the real successful postflight, never inferred
from a local readiness check. It resumes the timer and deletes only the successful
isolated secret copies. No data restore or config migration is automatic.

Completed evidence:

- Restic snapshot: `e623fd4fcd6a65c61772446b23fb2f0de7af79dbe0e6d66005ea15c223e156b4`;
- installed binary SHA-256: `03a4a8c1026bdcc27879f7a0557e81c25db803787f775b41eea8bb9a30a29023`;
- receipt: `/var/lib/cliproxyapi/deployments/v8.0.29/receipt.json` (`0600`);
- previous binary: `/var/lib/cliproxyapi/deployments/v8.0.29/previous-binary`;
- original binary SHA-256: `e3f952d10a9e9d20f4221decee8c8cf48bbfe56e7af4f1445aa8fc3f81711f80`;
- production config bytes unchanged; mode corrected from `0644` to `0600`;
- service active, tailnet HTTPS and `gpt-6-luna` Responses verified, backup timer active.

Failure handling: after transport uncertainty, inspect `status` and live service
metadata first, never repeat apply. Before the swap, a failed probe restarts the
original writer and timer without modifying its binary or data. After the swap,
the runner does not automatically roll back or restore auth. A separately approved
binary rollback must verify the saved original hash, stop the service, atomically
replace `/usr/local/bin/cliproxyapi` from `previous-binary`, start and postflight;
leave config/auth untouched. Data recovery follows the separate backup runbook.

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

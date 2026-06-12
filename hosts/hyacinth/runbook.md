# Runbook — hyacinth

## Inspect

```bash
ssh crocus 'pct exec 113 -- pgrep -af "hermes_cli.main gateway"; pct exec 113 -- tailscale status --self'
just hyacinth-check
```

## Apply declared state

Run from `marigold` in the infra repo:

```bash
just hyacinth-apply
```

The apply flow:

1. ensures CT `113` exists, provisioning via `pve-ct-provider` only if absent;
2. applies `hosts/hyacinth/hermes-clover-provider.json` to the local Hermes runtime config and `.env`, retrieving the runtime-only Clover API key from CT `115`;
3. syncs `~/code/agents/harness/hermes` to `/root/c/agents/harness/hermes` on the CT;
4. installs `hosts/hyacinth/systemd/hermes-gateway.service`;
5. ensures the Python venv exists and can import Hermes;
6. stops any unmanaged `hermes_cli.main gateway run` process;
7. enables and restarts `hermes-gateway.service`.

## Sync runtime only

```bash
just hyacinth-sync-dry-run
just hyacinth-sync
```

The sync copies the Hermes harness from `marigold`, including runtime auth/config/secrets that live there, while excluding generated local state such as logs, backups, venvs, node modules and macOS metadata.

Secrets are copied to the CT but never committed to this repo.

## Check

```bash
just hyacinth-check
```

Expected:

- CT `113` is running;
- Tailscale self identity responds;
- `/root/c/agents/harness/hermes/{config.yaml,auth.json,.env}` exist on the CT;
- `CLOVER_API_KEY` is present in the CT `.env` and can call `https://host.tailnet.example/v1/models`;
- `hermes-gateway.service` is enabled and active;
- a `hermes_cli.main gateway run --replace` process is present;
- journald logs are readable.

## Back up live runtime state

Run from `marigold` in the infra repo. The backup source is the live CT runtime under `/root/c/agents/harness/hermes`, not marigold's local Hermes checkout.

```bash
just hyacinth-backup-dry-run
just hyacinth-backup
just hyacinth-backup-check
just hyacinth-restore-smoke
```

Default repository:

```txt
rclone:gdrive_backup:hermes-hyacinth-runtime
```

Default password file:

```txt
~/code/agents/harness/hermes/.restic-password
```

Override with:

```bash
export HYACINTH_RESTIC_REPOSITORY='rclone:gdrive_backup:hermes-hyacinth-runtime'
export HYACINTH_RESTIC_PASSWORD_FILE='/path/to/restic-password'
```

Backed up runtime state:

- `state.db` via a consistent SQLite snapshot created inside the CT;
- `memories/`;
- `sessions/`;
- `cron/`;
- `.env`, `auth.json`, `config.yaml`, `SOUL.md`;
- gateway/channel/platform metadata when present.

The backup intentionally includes secrets. On restore, tokens in `auth.json` may be expired if the snapshot is old; run `hermes status` and re-authenticate providers as needed.

Legacy marigold runtime backup status:

- `com.jeremiealcaraz.hermes-restic-backup` is retired and must stay unloaded from launchd;
- the old repository `rclone:gdrive_backup:hermes` is not the live gateway runtime backup source anymore;
- the old active LaunchAgent plist was moved to `~/Library/LaunchAgents/disabled/`;
- stale local marigold backup work/log files were moved under `~/Library/Application Support/hermes-retired-marigold-runtime/`;
- do not re-enable the marigold job unless the live runtime ownership model changes again.

Retention is not applied by default. To apply the declared retention policy after a backup:

```bash
HYACINTH_RESTIC_FORGET=1 just hyacinth-backup
```

## Logs

```bash
ssh crocus 'pct exec 113 -- journalctl -u hermes-gateway -n 100 --no-pager'
```

Follow logs:

```bash
ssh crocus 'pct exec 113 -- journalctl -u hermes-gateway -f'
```

## Restart

```bash
ssh crocus 'pct exec 113 -- systemctl restart hermes-gateway.service'
```

## Safety

- Do not rename to `iris`; that name is reserved by an existing Proxmox node / host.
- Do not perform Tailscale reset/re-auth in this task.
- Keep real Hermes secrets out of Git; use `sync-runtime.sh` from `marigold` to refresh them on the CT.

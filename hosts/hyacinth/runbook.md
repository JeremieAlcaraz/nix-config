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
2. syncs `~/code/agents/harness/hermes` to `/root/c/agents/harness/hermes` on the CT;
3. installs `hosts/hyacinth/systemd/hermes-gateway.service`;
4. ensures the Python venv exists and can import Hermes;
5. stops any unmanaged `hermes_cli.main gateway run` process;
6. enables and restarts `hermes-gateway.service`.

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
- `hermes-gateway.service` is enabled and active;
- a `hermes_cli.main gateway run --replace` process is present;
- journald logs are readable.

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

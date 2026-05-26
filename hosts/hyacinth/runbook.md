# Runbook — hyacinth

## Inspect

```bash
ssh crocus 'pct exec 113 -- pgrep -af "hermes_cli.main gateway"; pct exec 113 -- tailscale status --self'
```

## Safety

- Do not rename to `iris`; that name is reserved by an existing Proxmox node / host.
- Before treating this as production, move the gateway process under systemd.

## Next steps

- Add `hermes-gateway.service`.
- Document config/secrets and restart/check flow.

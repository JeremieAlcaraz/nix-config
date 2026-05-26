# Runbook — clover

## Inspect

```bash
ssh crocus 'pct exec 115 -- systemctl is-active cliproxyapi-codex; pct exec 115 -- tailscale serve status'
```

## Runtime paths

- Config: `/etc/cliproxyapi/config.yaml` (contains sensitive values, do not commit as-is)
- Auth dir: `/var/lib/cliproxyapi/auth`

## Next steps

- Version a redacted config template.
- Add a check for Tailscale Serve and the local upstream on port 9768.

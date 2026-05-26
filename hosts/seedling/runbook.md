# Runbook — seedling

## Inspect

```bash
ssh crocus 'pct status 106; pct config 106'
```

## Safety

- Keep the CT stopped and marked as a Proxmox template unless intentionally refreshing it.
- Do not print, copy or commit `/etc/tailscale-template/authkey`.
- Prefer a dedicated rotation task before changing embedded Tailscale credentials.

## Next steps

- Document key rotation and clone validation in the dedicated template task.

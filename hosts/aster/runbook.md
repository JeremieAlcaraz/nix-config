# Runbook — aster

## Inspect

```bash
ssh crocus 'pct exec 112 -- hostname; pct exec 112 -- tailscale status --self; pct exec 112 -- chromium --version || true'
```

## Safety

- Treat as disposable unless a future task assigns a permanent role.
- Do not add production secrets without changing lifecycle and ownership.

## Next steps

- Decide whether this remains a long-lived sandbox or should be recreated on demand.

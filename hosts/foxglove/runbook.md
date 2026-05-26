# Runbook — foxglove

## Inspect while stopped

```bash
ssh crocus 'pct mount 109 && find /var/lib/lxc/109/rootfs/var/lib/surrealdb -maxdepth 2 -type d | head && pct unmount 109'
```

## Safety

- Do not start the service before replacing weak credentials and confirming the data should be kept.
- Treat this CT as `poc` / archive candidate until a retention decision is written down.

## Next steps

- Decide whether to export and delete, keep as archived, or declarativize SurrealDB properly.

# Runbook — foxglove

`foxglove` / CT `109` is an archived SurrealDB proof of concept. It is intentionally stopped and retained for future testing.

## Safe read-only inspection

```bash
ssh crocus 'pct status 109; pct config 109 | grep -E "^(hostname|rootfs|parent|net0):"'
just crocus-lxc-check
```

Expected:

- `status: stopped`;
- `hostname: foxglove`;
- rootfs retained on `local-zfs`;
- no active Tailscale identity for this CT.

## Archive policy

Keep the CT stopped. Do not start it, mount secrets, or expose SurrealDB without a future dedicated test/hardening task.

Rationale:

- the user wants to test SurrealDB later;
- the historical setup may have used weak `root/root` credentials;
- the current task is archive classification, not service operation.

## Future test checklist

Before starting CT `109` for a SurrealDB test:

1. Define purpose and expected test duration.
2. Create or rotate temporary credentials; do not reuse weak historical credentials.
3. Decide network exposure, ideally local-only first.
4. Export or back up `/var/lib/surrealdb/data.db` if existing data matters.
5. Start CT only for the maintenance/test window.
6. Validate SurrealDB health locally.
7. Decide after the test: re-archive stopped, delete after export, or declarativize properly.

## Unsafe without explicit approval

```bash
ssh crocus 'pct start 109'
ssh crocus 'pct exec 109 -- systemctl start surrealdb.service'
```

These commands are examples of what **not** to run as part of routine checks.

# Cosmos

`cosmos` is the dedicated Daisy LXC host for `oss`.

## Identity

- Hypervisor: `daisy`
- CTID: `127`
- Runtime: Debian 12 LXC
- Workload declaration: `services/oss/`
- Tailscale service: `svc:oss` → `cosmos:3010`; `svc:oss-ops` → `cosmos:8788`
- Runtime data: `/opt/daisy-apps/oss/data`

## Safe commands

```bash
just host-provision cosmos       # dry-run placeholder
just host-apply cosmos           # dry-run by default
just host-check cosmos           # read-only remote check
```

The repository promotion does not change CT placement, runtime paths, services, data, Tailscale or Notion. See [`runbook.md`](./runbook.md).

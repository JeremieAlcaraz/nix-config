# Peony

`peony` is the dedicated Daisy LXC host for `brand`.

## Identity

- Hypervisor: `daisy`
- CTID: `124`
- Runtime: Debian 12 LXC
- Workload declaration: `services/brand/`
- Tailscale service: `svc:brand` → `peony:3006`
- Runtime data: `/opt/daisy-apps/brand`

## Safe commands

```bash
just host-provision peony       # read-only provisioning plan
just host-provision peony check # remote read-only LXC drift check
just host-apply peony           # dry-run by default
just host-check peony           # read-only remote check
```

The repository promotion does not change CT placement, runtime paths, services, data, Tailscale or Notion. See [`runbook.md`](./runbook.md).

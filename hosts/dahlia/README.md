# Dahlia

`dahlia` is the dedicated Daisy LXC host for `imagia`.

## Identity

- Hypervisor: `daisy`
- CTID: `123`
- Runtime: Debian 12 LXC
- Workload declaration: `services/imagia/`
- Tailscale service: `svc:imagia` → `dahlia:3006`
- Runtime data: `/opt/daisy-apps/imagia/.local`

## Safe commands

```bash
just host-provision dahlia       # read-only provisioning plan
just host-provision dahlia check # remote read-only LXC drift check
just host-apply dahlia           # dry-run by default
just host-check dahlia           # read-only remote check
```

The repository promotion does not change CT placement, runtime paths, services, data, Tailscale or Notion. See [`runbook.md`](./runbook.md).

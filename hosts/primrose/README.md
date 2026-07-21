# Primrose

`primrose` is the dedicated Daisy LXC host for `cal-worker`.

## Identity

- Hypervisor: `daisy`
- CTID: `131`
- Runtime: Debian 12 LXC
- Workload declaration: `services/cal-worker/`
- Tailscale service: No inbound `svc:*`; outbound Calendar worker
- Runtime data: `/var/lib/cal-worker`

## Safe commands

```bash
just host-provision primrose       # read-only provisioning plan
just host-provision primrose check # remote read-only LXC drift check
just host-apply primrose           # dry-run by default
just host-check primrose           # read-only remote check
```

The repository promotion does not change CT placement, runtime paths, services, data, Tailscale or Notion. See [`runbook.md`](./runbook.md).

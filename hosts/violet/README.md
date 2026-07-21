# Violet

`violet` is the dedicated Daisy LXC host for `memos`.

## Identity

- Hypervisor: `daisy`
- CTID: `121`
- Runtime: Debian 12 LXC
- Workload declaration: `services/memos/`
- Tailscale service: `svc:memos` → `violet:5230`
- Runtime data: `/opt/daisy-apps/memos/data`

## Safe commands

```bash
just host-provision violet       # read-only provisioning plan
just host-provision violet check # remote read-only LXC drift check
just host-apply violet           # dry-run by default
just host-check violet           # read-only remote check
```

The repository promotion does not change CT placement, runtime paths, services, data, Tailscale or Notion. See [`runbook.md`](./runbook.md).

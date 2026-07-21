# Azalea

`azalea` is the dedicated Daisy LXC host for `content`.

## Identity

- Hypervisor: `daisy`
- CTID: `128`
- Runtime: Debian 12 LXC
- Workload declaration: `services/content/`
- Tailscale service: `svc:content` → `azalea:3011`
- Runtime data: `/opt/daisy-apps/content`, `/opt/daisy-apps/content/knowledge`, `/opt/daisy-apps/content/serve-root`

## Safe commands

```bash
just host-provision azalea       # read-only provisioning plan
just host-provision azalea check # remote read-only LXC drift check
just host-apply azalea           # dry-run by default
just host-check azalea           # read-only remote check
```

The repository promotion does not change CT placement, runtime paths, services, data, Tailscale or Notion. See [`runbook.md`](./runbook.md).

# Zinnia

`zinnia` is the dedicated Daisy LXC host for `inspiration`.

## Identity

- Hypervisor: `daisy`
- CTID: `122`
- Runtime: Debian 12 LXC
- Workload declaration: `services/inspiration/`
- Tailscale service: `svc:inspiration` → `zinnia:3005`
- Runtime data: `/opt/daisy-apps/inspiration`

## Safe commands

```bash
just host-provision zinnia       # read-only provisioning plan
just host-provision zinnia check # remote read-only LXC drift check
just host-apply zinnia           # dry-run by default
just host-check zinnia           # read-only remote check
```

The repository promotion does not change CT placement, runtime paths, services, data, Tailscale or Notion. See [`runbook.md`](./runbook.md).

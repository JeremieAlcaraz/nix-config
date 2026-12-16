# Lily

`lily` is the dedicated Daisy LXC host for `documents`.

## Identity

- Hypervisor: `daisy`
- CTID: `129`
- Runtime: Debian 12 LXC
- Workload declaration: `services/documents/`
- Tailscale service: `svc:mimidoc` → `lily:3013` (`svc:documents` reste un alias temporaire, à retirer)
- Runtime data: `/opt/daisy-apps/documents/generated`

## Safe commands

```bash
just host-provision lily       # read-only provisioning plan
just host-provision lily check # remote read-only LXC drift check
just host-apply lily           # dry-run by default
just host-check lily           # read-only remote check
```

The repository promotion does not change CT placement, runtime paths, services, data, Tailscale or Notion. See [`runbook.md`](./runbook.md).

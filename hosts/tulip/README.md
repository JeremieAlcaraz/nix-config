# Tulip

`tulip` is the dedicated Daisy LXC host for the native Gitea Actions queues `large-runner` and `ubuntu-latest`.

## Identity

- Hypervisor: `daisy`
- CTID: `130`
- Runtime: Debian 13 LXC
- Workload declaration: `services/gitea-large-runner/`
- Tailscale service: No inbound `svc:*`; native host-mode Gitea Actions runner without Docker or Podman
- Runtime data: `/root/runners/gitea-large-runner/data`

## Safe commands

```bash
just host-provision tulip       # read-only provisioning plan
just host-provision tulip check # remote read-only LXC drift check
just host-apply tulip           # dry-run by default
just host-check tulip           # read-only remote check
```

The repository promotion does not change CT placement, runtime paths, services, data, Tailscale or Notion. See [`runbook.md`](./runbook.md).

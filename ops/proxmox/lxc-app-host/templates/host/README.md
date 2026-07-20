# HOST_NAME

`HOST_NAME` is the dedicated LXC host for `WORKLOAD_NAME`.

## Identity

- Hypervisor: `HYPERVISOR_NAME`
- CTID: `CTID`
- Runtime: Debian 12 LXC
- Workload source: `services/WORKLOAD_NAME/`

## Safe commands

```bash
just host-provision HOST_NAME
just host-apply HOST_NAME
just host-check HOST_NAME
```

Provision and apply default to dry-run. Their generated scripts deliberately refuse mutation until the host-specific implementation is completed and reviewed.

See [`runbook.md`](./runbook.md).

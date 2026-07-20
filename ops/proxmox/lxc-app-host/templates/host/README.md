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

`secrets/HOST_NAME.yaml.example` is a plaintext schema with placeholders only. If secrets become required, create `secrets/HOST_NAME.yaml` explicitly with SOPS and then reference `repo://hosts/HOST_NAME/secrets/HOST_NAME.yaml` from the inventory.

See [`runbook.md`](./runbook.md).

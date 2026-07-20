# HOST_NAME

`HOST_NAME` is a first-class Proxmox QEMU virtual machine.

## Identity

- Hypervisor: `HYPERVISOR_NAME`
- VMID: `VMID`
- Workload declarations: `services/`

## Safe commands

```bash
just host-provision HOST_NAME
just host-apply HOST_NAME
just host-check HOST_NAME
```

Generated scripts are safe placeholders: dry-run is the default and runtime apply is refused until host-specific logic is reviewed.

`secrets/HOST_NAME.yaml.example` contains placeholders only. Create `secrets/HOST_NAME.yaml` explicitly with SOPS before declaring it in the inventory.

See [`runbook.md`](./runbook.md).

# Verbena

Verbena is the node-local NixOS minimal QEMU template on **Crocus**, fixed at **VMID 104** on `local-zfs`.

Its canonical identity is `verbena` in Git, Proxmox, and the Machines view. The shared role is expressed by the `nixos-minimal-template` tag; no secondary runtime-name alias exists.

## Operations

```bash
just host-check verbena
just nixos-template-normalize verbena dry-run
```

`apply` is blocked unless the operator repeats the canonical name as an explicit confirmation. See [runbook.md](runbook.md).

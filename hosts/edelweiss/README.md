# Edelweiss

Edelweiss is the node-local NixOS minimal QEMU template on **Muscari**, fixed at **VMID 101** on `local-zfs`.

Its canonical identity is `edelweiss` in Git, Proxmox, and the Machines view. The shared role is expressed by the `nixos-minimal-template` tag; no secondary runtime-name alias exists.

## Operations

```bash
just host-check edelweiss
just nixos-template-normalize edelweiss dry-run
```

`apply` is blocked unless the operator repeats the canonical name as an explicit confirmation. See [runbook.md](runbook.md).

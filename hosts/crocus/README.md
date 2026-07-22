# Crocus

Crocus is a first-class Proxmox node in the homelab cluster. It provides node-local ZFS capacity for VMs, LXCs and the Verbena NixOS template.

Guests are not declared inside this directory: each durable VM or container owns its own `hosts/<name>/inventory.yaml`. Relations are derived from `spec.placement.hypervisor`.

## Read-only check

```bash
just host-check crocus
```

See `runbook.md` for node maintenance boundaries. Guest lifecycle, storage mutation, Tailscale and service changes are outside routine repository convergence.

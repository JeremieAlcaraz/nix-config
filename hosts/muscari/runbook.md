# Runbook — Muscari

Muscari is a first-class Proxmox node with node-local ZFS storage. It owns node capacity and the Edelweiss template; every durable guest remains a separate first-class host.

## Read-only checks

```bash
just host-check muscari
just host-check edelweiss
```

## Operations

Before node maintenance, inspect quorum, running guests, storage health, replication and tasks. Reboots, storage mutation, template conversion and guest migration require explicit approval. Never delete or replace VMID 101 as part of routine convergence.

# Runbook — Iris

Iris is a first-class Proxmox node in the homelab cluster. It owns only its node capacity; guests remain declared in their own `hosts/<guest>/` directories.

## Read-only checks

```bash
just host-check iris
```

The check queries `/nodes/iris/status` and does not modify guests, storage, networking or services.

## Operations

Node upgrades, reboots, storage changes and guest migration require a dedicated reviewed operation. Before maintenance, inspect cluster quorum, running guests, backups and pending tasks. Use guest inventories rather than creating nested declarations under Iris.

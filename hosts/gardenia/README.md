# Gardenia

First-class inventory owner for Twenty CRM, Daisy CT126. The CT and its Tailscale node are intentionally stopped. Twenty remains a multi-service Podman Compose exception with PostgreSQL, Redis and persistent volumes.

- Inventory: `inventory.yaml`
- Workload: `services/twenty/`
- Runbook: `runbook.md`

Safe commands:

```bash
just host-provision gardenia
just host-provision gardenia check
just host-check gardenia
```

There is deliberately no normal management apply operation. Starting CT126 or restoring Twenty requires separate explicit approval.

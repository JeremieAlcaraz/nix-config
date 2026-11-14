# Lotus

First-class inventory owner for Garage/S3, CT120 on Daisy. Garage remains an explicit Podman exception because it is foundational storage for other workloads and bucket website endpoints.

- Inventory: `inventory.yaml`
- Workload: `services/garage/`
- Runbook: `runbook.md`
- Endpoint policy: `docs/reference/garage-endpoint-policy.md`

Default management is non-mutating:

```bash
just host-provision lotus
just host-apply lotus
just host-check lotus
```

Use explicit `apply` only during an approved operation. Restoring Garage data is a separate destructive step.

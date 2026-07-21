# Lotus reconstruction runbook

Lotus is Daisy CT120 and owns the Garage/S3 workload. Repository promotion does not authorize a runtime migration, data restore, service restart, Tailscale cutover or Proxmox mutation.

## Normal checks

```bash
just host-provision lotus check
just host-check lotus
```

## Approved reconstruction

1. Review `inventory.yaml`, the selected Restic snapshot and the blast radius of every Garage-backed service.
2. Run `just host-provision lotus` and `just host-apply lotus` offline.
3. Provision explicitly with `just host-provision lotus apply`.
4. Apply the Podman declaration with an approved secret source using `just host-apply lotus apply`.
5. Restore data using `services/garage/backup/README.md`; this is never implicit in host apply.
6. Run `just host-check lotus`, validate S3, K2V and website endpoints, then verify backup timers.

Rollback keeps CT120, the previous data tree, service unit and pinned image available until all consumers pass. Never delete or overwrite the old data before validation.

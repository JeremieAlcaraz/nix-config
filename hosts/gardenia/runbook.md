# Gardenia reconstruction and resume runbook

Gardenia is Daisy CT126 and owns Twenty CRM. Its desired state remains `stopped`; normal checks must not start it or require its Tailscale identity to be online. The production guest runs Debian 13, which is therefore the reconstruction template even when the currently observed CT/runtime state is temporarily `running`. Desired and observed lifecycle state must not be conflated, and certification must preserve the observed production state byte-for-byte.

## Safe validation

```bash
just host-provision gardenia check
just host-check gardenia
```

The default provisioning command is offline dry-run. An explicit provisioning apply converges the CT boundary and leaves it stopped.

## Resume or reconstruction boundary

A resume is a separate runtime operation, not part of this inventory migration. Before approval, review:

- the PostgreSQL and server-data volumes;
- `services/twenty/compose.yml` and the pinned release;
- the transactional backup preparation script;
- the selected Restic snapshot;
- the existing remote `.env` and rollback copies.

Follow `services/twenty/backup/README.md`. Restore to staging, validate database and local storage together, and keep old volumes. Do not change `svc:twenty` until local validation succeeds. If validation fails, stop the stack, restore the previous units/volumes and return CT126 to the stopped state.

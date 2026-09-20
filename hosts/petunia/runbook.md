# Runbook — Petunia

## Purpose

Operate the dedicated MimiMacro LXC while keeping machine creation, secret installation, state restore, runtime deployment and service publication as independent boundaries.

## Reconstruction order

1. `just host-provision petunia` and review the plan.
2. After explicit approval, provide the one-use auth-key file and create CT 160.
3. Validate machine identity with the provider check.
4. Install the MimiMacro pairing token through its dedicated workflow.
5. Copy and verify state from Heather while Heather remains the active service host.
6. Deploy the native runtime and run loopback checks on Petunia.
7. Configure and restore-smoke the required backup.
8. Cut over `svc:mimimacro` through the declarative Tailscale workflow.
9. Validate extension access, MimiHome delivery and replay idempotence.
10. Remove the temporary Heather runtime only after the rollback window.

## Commands

```bash
just host-provision petunia
just host-apply petunia
just host-check petunia

hosts/petunia/services/mimimacro/install-token.sh dry-run
hosts/petunia/services/mimimacro/migrate-state.sh dry-run
hosts/petunia/services/mimimacro/deploy-runtime.sh dry-run
```

## Failure boundaries

- Provision failure: preserve the CT for diagnosis; do not improvise cleanup.
- State-copy failure: the migration trap restarts Heather; Petunia must not be published.
- Runtime failure: Heather remains the only service advertiser.
- Cutover failure: drain Petunia before restoring Heather advertisement.
- Never merge state written independently by both hosts.

Destruction and Notion mutation are intentionally absent and require separate approval.

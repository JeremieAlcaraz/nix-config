# MimiMacro migration to Petunia

The application contract is defined by `mimimacro/docs/STATE-MIGRATION.md` and `scripts/state-bundle.py`.

## Safe order

1. Provision Petunia and validate machine readiness.
2. Install the existing extension pairing token with `install-token.sh`.
3. Run `migrate-state.sh`: it briefly stops Heather, creates and verifies a secret-free portable bundle, restores it to an empty Petunia state directory, streams the MimiHome destination credential separately, then restarts Heather.
4. Deploy the runtime to Petunia and validate loopback health. Heather remains the sole `svc:mimimacro` advertiser.
5. Exercise Petunia through loopback before the separate VIP cutover workflow.
6. Drain Heather, advertise from Petunia, validate HTTPS and replay idempotence.
7. Keep Heather intact but inactive during the rollback window.
8. Decommission Heather only through infra issue #799.

## Independent approvals

```bash
./install-token.sh apply MIMIMACRO-TOKEN-PETUNIA
./migrate-state.sh apply MIMIMACRO-STATE-PETUNIA
MIMIMACRO_RUNTIME_CONFIRMATION=MIMIMACRO-RUNTIME-PETUNIA just host-apply petunia apply
```

Provisioning, token install, state migration, runtime deployment, VIP cutover and Heather removal are separate mutation boundaries.

## Rollback

Before cutover, any failure leaves Heather restarted and authoritative. After cutover, drain Petunia before re-advertising Heather. Never advertise both hosts simultaneously and never merge two writable state trees.

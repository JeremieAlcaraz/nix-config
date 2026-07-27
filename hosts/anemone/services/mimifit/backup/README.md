# MimiFit backup and restore gate

PocketBase is installed on Anemone and stores technical database state under:

```text
/var/lib/mimifit/pb_data
```

The inventory therefore declares:

```yaml
backup:
  required: true
  configured: false
```

This is an active cutover blocker. Until issue #147 completes the contract below:

- do not create the real superuser or application account;
- do not import personal MimiFit data;
- do not advertise Tailscale Serve or a `svc:*` service;
- do not change the deployed source commit, migrations, or PocketBase version once `data.db` exists.

Issue #147 must implement and verify:

- a consistent PocketBase/SQLite backup method;
- encrypted off-host storage;
- retention and pruning;
- backup before migrations or binary upgrades;
- an isolated restore rehearsal;
- post-restore PocketBase health and migration checks;
- synthetic, non-personal integrity evidence.

The current deployment script intentionally refuses a release change when persistent state exists and this backup gate is still unresolved.

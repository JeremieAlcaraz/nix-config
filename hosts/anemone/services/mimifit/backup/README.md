# MimiFit backup and restore

Backup is required but not configured because PocketBase and personal MimiFit data are not deployed yet.

Before application cutover, the dedicated deployment issue must define and test:

- the authoritative PocketBase data path (`/var/lib/mimifit` unless revised explicitly);
- a consistent snapshot or application-aware backup method;
- encrypted off-host storage;
- retention and pruning;
- a restore rehearsal on disposable infrastructure;
- post-restore PocketBase and data integrity checks.

Do not create personal data, advertise a Tailscale service or mark `spec.backup.configured` true until this procedure contains verified commands and evidence.

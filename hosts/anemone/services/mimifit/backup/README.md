# MimiFit backup and restore

PocketBase and personal MimiFit data are not deployed yet, so the inventory declares `backup.required: false` (#639). This deferral is only valid while `/var/lib/mimifit` does not exist and no MimiFit service runs on CT132.

At application cutover, the deployment issue MUST flip `backup.required` to `true` and implement the contract below before any personal data is created.

Before application cutover, the dedicated deployment issue must define and test:

- the authoritative PocketBase data path (`/var/lib/mimifit` unless revised explicitly);
- a consistent snapshot or application-aware backup method;
- encrypted off-host storage;
- retention and pruning;
- a restore rehearsal on disposable infrastructure;
- post-restore PocketBase and data integrity checks.

Do not create personal data, advertise a Tailscale service or mark `spec.backup.configured` true until this procedure contains verified commands and evidence.

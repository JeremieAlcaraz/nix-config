# Dandelion Gitea — LXC and Restic architecture study

Issue: [#617 — Evaluate Gitea LXC migration and Restic backup architecture](http://host.tailnet.example:3000/jeremiealcaraz/infra/issues/617)

Date: 2026-07-22

## Executive decision

### Recommendation

Adopt an LXC as the approved long-term target, while keeping the cutover gated by backup and runner prerequisites.

Proceed in this order:

1. keep PostgreSQL;
2. replace full daily archives with a portable Restic application backup on the current VM as a transitional safety layer;
3. design and deploy a replacement for the standard `ubuntu-latest` Actions runner;
4. validate a complete Restic restore independently;
5. provision and validate the identity-preserving Dandelion LXC;
6. cut over only after the backup, runner and rollback gates pass;
7. retain the former VM powered off for the approved rollback window, then retire it explicitly.

The current VM's disk weight is mostly caused by the colocated Actions runner and non-deduplicated archives, but the VM still carries a dedicated guest kernel, QEMU process and nearly fixed 4 GiB memory envelope on the Proxmox host. The LXC target is therefore justified by the user's explicit efficiency preference: it shares the host kernel, applies a cgroup memory limit and avoids keeping a full VM allocated for a forge whose steady-state services use far less memory. Restic and runner separation remain prerequisites because they make the cutover safe and keep containers out of the future forge CT.

### Decision matrix

| Decision | Result | Reason |
|---|---|---|
| Keep PostgreSQL | **GO** | The database is small enough to operate cheaply, but the instance is write-heavy through Actions; Gitea warns that database-type conversion is poorly tested and SQLite does not scale. |
| Migrate PostgreSQL to SQLite | **NO-GO** | Little resource saving, conversion risk, weaker concurrency path and a likely future reverse migration. |
| Replace daily tar archives with Restic | **GO** | Removes full-copy growth, adds deduplication, checks and portable restore semantics. |
| Separate the standard Actions runner | **GO, prerequisite** | Runner storage is larger than Gitea and PostgreSQL combined; Tulip currently covers only `large-runner`, not `ubuntu-latest`. |
| Configure PBS now | **NO-GO in this epic** | No PBS storage or backup job exists; Poppy and `pbs-poppy` were deliberately retired without replacement. Creating a new PBS is a separate infrastructure decision. |
| Identity-preserving VM-to-LXC migration | **GO after gates** | The LXC is the selected target, but the runner and portable restore must be solved before cutover. |
| Keep the VM as the final architecture | **NO-GO** | It would retain QEMU/guest-kernel overhead and a 4 GiB VM envelope contrary to the desired lightweight host model. |

## Scope and safety

This study was read-only against production, except for a temporary logical PostgreSQL dump written under `/var/tmp` and deleted immediately after validation. It did not create or modify a VM/CT, change Tailscale, stop a service, move data, alter Notion, change secrets, or modify the running backup pipeline.

## Observed baseline

### Machine

| Property | Current value |
|---|---:|
| Hypervisor | `muscari` |
| Guest | QEMU VM 105 |
| vCPU | 4 |
| RAM | 4 GiB |
| Swap | 2 GiB |
| Disk | 104 GiB |
| Root used | 80.8 GB / 109.2 GB, 78% |
| Gitea | 1.26.0 |
| OS | NixOS 24.11 |

Proxmox week RRD data shows a low baseline around 2–3% of the four allocated CPUs, with short workload/backup bursts and no sustained memory-pressure signal. The VM remains responsive and Gitea is not CPU-bound.

### Runtime memory

| Service | Current | Observed systemd peak |
|---|---:|---:|
| Gitea | 402 MB | 536 MB |
| PostgreSQL | 102 MB | 1.61 GB |
| Promtail | 35 MB | 172 MB |
| Tailscale | 82 MB | 534 MB |
| Runner supervisor | <1 MB when idle | 13 MB |

The PostgreSQL peak includes transient work and cache. At the time of measurement, Linux reported about 3.07 GB available memory. The Proxmox RRD memory figure frequently approaches the configured limit because it includes reclaimable guest cache; memory PSI was effectively zero for most samples.

### Storage attribution

| Path/component | Size |
|---|---:|
| `/var/lib/gitea` | 10.36 GB |
| Gitea repositories | 2.23 GB |
| Gitea data, including LFS/packages/attachments/actions data | 8.13 GB |
| PostgreSQL cluster | 1.24 GB |
| Gitea database | 977 MB |
| Podman storage | 23.61 GB |
| Local Gitea backup archives | 32.04 GB |
| Nix store | 4.12 GB |

Podman reports 31 images and 12 volumes. Images use about 4.35 GB and local volumes about 15.29 GB, before the remaining overlay metadata and writable layers. About 3.59 GB of image data is currently reclaimable, but the durable fix is to remove the standard runner from the forge host.

Local archives and container storage account for about **55.6 GB**, far more than Gitea and PostgreSQL combined. Replacing the archives and runner can reduce the active footprint to roughly 20–30 GB without moving the forge.

### Workload

| Object | Count |
|---|---:|
| Users | 1 |
| Repositories | 109 |
| Issues | 3,638 |
| Releases | 438 |
| Packages | 16 |
| Actions tasks | 5,752 |

The database is dominated by Actions history:

| Table | Total size |
|---|---:|
| `action_task` | 856 MB |
| `action_run` | 18.9 MB |
| `action_run_job` | 16.7 MB |
| `comment` | 16.6 MB |
| `action` | 15.4 MB |

`action_task` alone represents about 88% of the database. Gitea's configured/default Actions retention must be reviewed during runner separation, but destructive history cleanup is not part of this study.

### Current backup behavior

Successful daily jobs typically finish between 02:31 and 02:38 after starting around 02:00. Each full archive is currently about 10.7 GB. Three local copies consume about 32 GB; remote copies repeat most unchanged repository and LFS content.

The OAuth failure covered by #616 is repaired. The 2026-07-22 archive is present locally and remotely and passed `rclone check`.

## Database decision

Keep PostgreSQL.

Gitea 1.26 supports PostgreSQL and SQLite, but its official database preparation documentation explicitly warns that conversion from one database type to another is not well tested and that SQLite does not scale. This production forge has a small user count but a non-trivial write workload from Actions, issues, packages, statuses and automation.

PostgreSQL is not the source of the machine's storage problem. Removing it would save roughly 1.2 GB of disk and a few hundred MB of normal memory while introducing the highest-risk data conversion in the project.

A read-only production benchmark produced a native custom-format dump:

| Test | Result |
|---|---:|
| Command format | `pg_dump --format=custom --compress=6` |
| Source database | 977 MB |
| Dump size | 473 MB |
| Duration | 111 seconds |
| `pg_restore --list` | success |
| Temporary dump | deleted after test |

PostgreSQL documents that `pg_dump` creates a consistent database export without blocking readers or writers. Gitea still needs to be stopped when coupling that dump with repositories and files, because the database and filesystem must represent the same application state.

## Runner decision

The standard runner must be separated before an LXC cutover.

Current registrations:

| Runner | Status | Label |
|---|---|---|
| `dandelion-runner` | online | `ubuntu-latest` |
| `daisy-large-runner` on Tulip | online | `large-runner` |
| legacy Poppy runner | offline | `large-runner` |

Tulip is intentionally a native host-mode runner. It does not provide the container-backed `ubuntu-latest` contract currently offered by Dandelion, and the repository contains workflows that explicitly request `ubuntu-latest`. Tulip's documentation also records kernel/`crun` failures from unsafe nested-container patterns in an unprivileged LXC.

Therefore, simply deleting the Dandelion runner would break the standard runner contract. The follow-up design must choose one of:

1. adapt all eligible workflows to Tulip host mode and provide required tools declaratively;
2. create a dedicated standard runner VM with a container runtime;
3. temporarily repurpose the former Dandelion VM as a runner after the forge cutover.

Option 2 is the cleanest general contract. Option 1 is lighter but requires auditing workflows across all repositories. Option 3 is useful only as a rollback-friendly transition.

## Restic target design

### Repository

Use the dedicated Gitea Google Cloud OAuth client created under #616 and a new workload-specific Restic password stored in SOPS.

Proposed repository:

```text
rclone:gdrive:gitea-restic
```

The repository path and password must be portable to the current VM and any future CT. OAuth preflight must complete before Gitea is stopped.

### Coherent snapshot sequence

```text
1. Check local free space and acquire a systemd/flock lock.
2. Verify the Restic repository and perform a read/write remote preflight.
3. Stop Gitea with a trap that always attempts restart.
4. Run pg_dump --format=custom into a protected staging directory.
5. Back up the dump, /var/lib/gitea and a non-secret restore manifest in one Restic snapshot.
6. Restart Gitea immediately after Restic completes or fails.
7. Verify Gitea HTTP and SSH health.
8. Run retention separately after successful backup.
9. Run scheduled restic check and restore smoke tests independently.
```

The dump must be included in the same Restic snapshot as the Gitea filesystem. Backing up `pg_dump` through a separate `--stdin-from-command` snapshot is valid for the database alone, but would not provide one shared snapshot ID for the database and repositories.

### Included data

- `/var/lib/gitea/repositories`
- `/var/lib/gitea/data`
- `/var/lib/gitea/custom`
- `/var/lib/gitea/.ssh` when present
- custom-format PostgreSQL dump
- Gitea/PostgreSQL/NixOS version manifest
- restore instructions and expected ownership

Logs, temporary files and regenerable indexes should be excluded only after a restore test proves they are unnecessary.

### Retention proposal

```text
keep-daily   7
keep-weekly  4
keep-monthly 6
```

Run `forget --prune` separately from the backup service so a long prune cannot extend application downtime. Run `restic check` weekly and a sampled `--read-data-subset` check more frequently if Drive latency permits.

### Prototype validation

A local, secret-free prototype created two Restic snapshots, changed both a database fixture and repository fixture, ran a full `restic check`, restored the latest snapshot, and compared a deterministic tree hash. Results:

- two snapshots created;
- repository check passed;
- restored file tree matched the source;
- temporary repository and password were deleted.

This validates the Restic command topology, not production restore readiness. A real Gitea restore remains mandatory before cutover.

## PBS decision

PBS is not currently available. The Proxmox cluster has no configured PBS storage and no backup jobs. Repository documentation states that `pbs-poppy` was deliberately retired without replacement and that recovery relies on declarative rebuilds and application-level backups.

Proxmox officially recommends PBS when available and supports low-downtime LXC snapshot backups on snapshot-capable storage. However, introducing PBS is larger than the Dandelion migration and contradicts the current explicit fleet decision unless opened as a separate architecture project.

For this epic:

- Restic is the portable off-site backup;
- Git/Nix/SOPS are the rebuild source;
- a new PBS is deferred;
- optional Proxmox snapshots may support short rollback but do not replace an off-host backup.

## VM versus LXC options

| Option | Benefits | Costs/risks | Recommendation |
|---|---|---|---|
| Keep current VM and current backup | No change | 30+ GB archives, runner blast radius, long backup | Reject |
| Keep VM, add Restic, separate runner | Creates the portable backup and removes the migration blockers | VM overhead remains | **Transitional only** |
| LXC + PostgreSQL + separated runner | Shares the host kernel, enforces a smaller memory limit, removes QEMU overhead and produces a focused forge host | Identity cutover, restore risk, NixOS LXC validation, separate runner still required | **Selected target after gates** |
| LXC + SQLite | Fewer services | Risky conversion, weaker scaling path, little saving | Reject |

## Conditional LXC target

If the optimized VM still justifies migration, use:

| Property | Initial target |
|---|---|
| Final canonical identity | `dandelion` |
| Guest type | unprivileged LXC |
| CPU | 2 cores |
| RAM | 3 GB, with 1 GB swap and an explicit review if restore tests need temporary headroom |
| Swap | 1 GB |
| Root disk | 64 GB on `local-zfs` |
| Runtime | native Gitea + native PostgreSQL |
| Nested container runtime | none |
| Runner | external |
| Backup | Restic application snapshot |
| Tailscale | final identity `dandelion`, temporary non-conflicting identity during validation |

Start with a 3 GB LXC memory limit. Gitea and PostgreSQL steady state is well below this, while the 1 GB swap allowance and removal of the local runner provide protection against short peaks. Restore tests must prove that the limit is sufficient; temporary migration headroom can be granted explicitly without making 4 GB the permanent target.

## Identity-preserving cutover contract

The final canonical name remains `dandelion`.

During parallel validation, the replacement must use a temporary non-conflicting identity and must not advertise `svc:gitea`. At cutover:

1. stop writes and take the final Restic snapshot;
2. stop the old VM;
3. verify the old Tailscale identity and service advertisements are inactive;
4. assign the final `dandelion` identity to the replacement;
5. advertise `svc:gitea` through the repository's declarative Tailscale flow;
6. validate HTTP, API and SSH host-key behavior;
7. preserve the old VM powered off for the approved rollback window.

The final `hosts/dandelion/inventory.yaml` should be updated in place from `proxmox-qemu` to `proxmox-lxc`. Migration history must preserve the former VMID 105 in the runbook rather than creating two active canonical Dandelion hosts.

## Test gates before any LXC mutation

### Backup gate

- three consecutive automatic Restic snapshots;
- `restic check` success;
- complete restore into an isolated target;
- PostgreSQL restore and Gitea startup;
- repository object and LFS checks;
- documented RPO and measured RTO.

### Runner gate

- replacement `ubuntu-latest` runner online;
- canary workflow succeeds;
- representative image/build workflows succeed;
- Dandelion runner can be disabled without pending jobs.

### Application gate

- HTTP UI and API;
- SSH clone/fetch/push;
- repository creation;
- LFS upload/download;
- packages pull/push;
- releases and attachments;
- issues/comments/statuses;
- Actions and webhooks;
- metrics, logs and alerts.

### Infrastructure gate

- inventory v1 validation;
- reconstruction scripts and dry-run;
- Magnolia cache-first NixOS build;
- explicit Proxmox mutation approval;
- Git/Proxmox/Tailscale/Notion consistency;
- rollback rehearsal before cutover.

## Expected benefits of the phased approach

- reclaim roughly 30 GB by retiring full local archives after verified Restic retention;
- reclaim most of the 23.6 GB Podman footprint after runner separation;
- remove build CPU/memory/IO bursts from the forge host;
- keep the proven PostgreSQL data model;
- gain deduplicated, encrypted and checkable off-site snapshots;
- make a future VM-to-LXC move a normal Restic restore rather than a bespoke migration;
- avoid changing database, guest type, runner and backup mechanism in one cutover.

## Follow-up issue impact

- #619 remains on hold only until Restic restore and standard-runner gates are ready; the LXC is now the approved target.
- #620 remains useful for the identity-preserving cutover design.
- #622 should cover portable Restic only; PBS must be removed or explicitly deferred.
- #623 remains the mandatory real restore validation.
- #624 must include creation or validation of a standard `ubuntu-latest` runner, not only Tulip.
- #625 remains the rollback-window and retirement gate.

## Official references

- Gitea database preparation and SQLite warning: <https://docs.gitea.com/installation/database-prep>
- Gitea backup consistency: <https://docs.gitea.com/administration/backup-and-restore>
- Gitea Actions retention: <https://docs.gitea.com/administration/config-cheat-sheet#actions-actions>
- PostgreSQL `pg_dump`: <https://www.postgresql.org/docs/current/app-pgdump.html>
- Restic backup and command input behavior: <https://restic.readthedocs.io/en/stable/040_backup.html>
- Proxmox backup modes and PBS guidance: <https://pve.proxmox.com/pve-docs/chapter-vzdump.html>
- Local inventory contract: `docs/inventory/HOST-INVENTORY-V1.md`
- Current Dandelion declarations: `hosts/dandelion/`
- Current Tulip runner contract: `hosts/tulip/services/gitea-large-runner/README.md`

# Infrastructure restore validation — 2026-07-19

Issue: [#473](http://host.tailnet.example:3000/jeremiealcaraz/infra/issues/473)

## Goal

Validate the recovery mechanisms that replace full PBS snapshots: Daisy Restic repositories, application/database backups, NixOS builds from Magnolia, and SOPS/age access.

All restores were isolated and temporary. No production data path, database, VM, CT, or running service was overwritten.

## Summary

| Recovery class | Result | Notes |
| --- | --- | --- |
| Daisy Restic repositories | Pass with one contract follow-up | All ten repositories were read and restored; Documents restored an intentionally/possibly empty tree pending #573 |
| Gitea archive and PostgreSQL | Pass with local-retention bug | Remote SHA256, outer/nested archives and database restore passed; local retention is broken in #572 |
| Whitelily application/PostgreSQL | Pass | Latest migration archive checksum, extraction and isolated DB restore passed |
| NixOS declarations and disposable VM | Pass | Six production closures built on Magnolia; a disposable Mimosa bootstrap VM built and reached the NixOS login prompt |
| SOPS/age | Pass | All 13 encrypted YAML files decrypted successfully without logging values |

## Daisy Restic validation

### Runtime state

The Restic timer and last service result were checked on every active Daisy application CT:

- Lotus/Garage: active, success
- Violet/Memos: active, success
- Zinnia/Inspiration: active, success
- Dahlia/Imagia: active, success
- Peony/Brand: active, success
- Freesia/Dashboard: active, success
- Cosmos/OSS: active, success
- Azalea/Content: active, success
- Lily/Documents: active, success
- Gardenia/Twenty: intentionally stopped; its repository was validated from Violet without starting the CT

### Non-destructive sample restores

Each independent repository was opened from its off-site rclone remote. A file from the latest current snapshot was restored into `/tmp`, checked as non-empty, and deleted afterward. Documents has an empty source directory, so its directory tree was restored and validated instead.

| App | Snapshot | Restored evidence | Restore time |
| --- | --- | --- | ---: |
| Garage | `5608ca73` | `/opt/daisy-apps/garage/data/.DS_Store` | 24 s |
| Memos | `95bf96c8` | thumbnail cache PNG | 117 s |
| Inspiration | `b01b1dab` | runtime file from app tree | 15 s |
| Imagia | `176746c8` | `.local/comments.json` | 45 s |
| Brand | `1d3943e3` | native deploy marker | 99 s |
| Dashboard | `d3742d60` | `appdata/db/db.sqlite` | 115 s |
| Twenty | `577f6808` | transaction-safe PostgreSQL schema dump | 120 s |
| OSS | `d96dd7bb` | persisted status log | 38 s |
| Content | `6adf9e42` | KiwiFS state configuration | 13 s |
| Documents | `997e7703` | empty `generated/` directory tree | 17 s |

### Database integrity from Restic

Restored SQLite/PocketBase files were checked with `PRAGMA integrity_check`:

- Dashboard `db.sqlite`: `ok`
- Brand `auxiliary.db`: `ok`
- Brand `data.db`: `ok`
- OSS `auxiliary.db`: `ok`
- OSS `data.db`: `ok`

Finding: the latest Documents snapshot is valid but contains 0 B of file data. Follow-up: #573.

## Gitea restore validation

Validated remote archive: `gitea_backup_20260719_020501.tar.gz`.

### Full remote integrity stream

The complete archive was streamed from Google Drive without storing it on Dandelion:

- SHA256 matches the remote sidecar;
- gzip/tar stream is readable;
- outer archive contains the restore README, SSH keys, configuration, PostgreSQL dump, nested data archive and restore script;
- elapsed time: 151 seconds.

### PostgreSQL restore

The SQL dump was streamed from the remote archive and restored into a temporary PostgreSQL database:

- restore completed with `ON_ERROR_STOP=1`;
- 112 public tables;
- 108 repository rows;
- temporary database removed after validation;
- elapsed time including remote extraction: 497 seconds.

### Repository/data archive

The nested `gitea_data.tar.gz` was streamed and fully listed:

- 64,894 archive entries;
- 56,428 entries under `gitea/repositories/`;
- package data and repository objects are present;
- elapsed time: 421 seconds.

Finding: `/var/backups/gitea` is empty immediately after successful upload despite `retentionLocal = 7`, and notification logs show an `ls` error for the deleted archive. Follow-up: #572.

## Whitelily restore validation

Latest migration archive: `n8n_migration_20260719_000216.tar.gz`.

- SHA256 sidecar verification: pass
- archive extraction: pass
- expected artifacts present: migration config, SQL dump, README, environment inventory and application-data archive
- PostgreSQL restore into temporary database: pass
- public tables: 108
- workflow rows: 159
- temporary database and extracted data removed afterward

The two active backup timers report success. Their overlap should remain documented, but the migration archive is independently restorable.

## NixOS reconstruction validation

A clean detached worktree was created on Magnolia from `origin/main`; the dirty `/etc/nixos` checkout was not modified.

The following production system closures built successfully in one Magnolia invocation:

- Dandelion
- Hawthorn
- Magnolia
- Mimosa
- Myosotis
- Whitelily

Total build/evaluation time: 622 seconds.

A disposable VM artifact was then built from `nixosConfigurations.mimosa-bootstrap.config.system.build.vm` on Magnolia:

- VM artifact build: 196 seconds;
- isolated QCOW2 disk created under `/tmp`;
- VM booted through QEMU without KVM acceleration;
- serial console reached `Welcome to NixOS 24.11` and the `mimosa login:` prompt;
- VM process was stopped by the validation timeout after reaching the login prompt;
- temporary disk, console logs, worktrees and build logs were removed.

This proves that the declared bootstrap configuration can be assembled into a disposable bootable NixOS machine. Boot under software TCG took several minutes because Magnolia does not expose KVM to this validation process; a real Proxmox VM is expected to boot faster.

## SOPS and recovery dependencies

The following encrypted files were decrypted to `/dev/null` successfully from Marigold without exposing values:

- `acacia.yaml`
- `camellia.yaml`
- `common.yaml`
- `dandelion.yaml`
- `hawthorn.yaml`
- `magnolia.yaml`
- `marigold.yaml`
- `mimosa.yaml`
- `minimal.yaml`
- `myosotis.yaml`
- `orchid.yaml`
- `poppy.yaml`
- `whitelily.yaml`

Result: 13/13 files accessible with the current recovery key context.

## Follow-ups

- #572 — fix Gitea local retention and notification ordering.
- #573 — decide whether Documents' empty generated-data backup is expected.

## Cleanup performed

- Temporary Restic restore directories removed from all CTs used for validation.
- Temporary PostgreSQL databases removed from Dandelion and Whitelily.
- Temporary extracted SQL/data directories removed.
- Temporary Magnolia VM disk, logs and detached worktrees removed.
- Production services were not stopped or modified.

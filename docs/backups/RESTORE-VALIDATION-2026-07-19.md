# Infrastructure restore validation — 2026-07-19

> Update 2026-07-21: Whitelily was subsequently decommissioned in #609. Its final 2026-07-20 archive was checksum-verified, extracted and imported into an isolated PostgreSQL instance; the original results below remain historical evidence.

Issue: [#473](http://host.tailnet.example:3000/jeremiealcaraz/infra/issues/473)

## Goal

Validate the recovery mechanisms that replace full PBS snapshots: Daisy Restic repositories, application/database backups, NixOS builds from Magnolia, and SOPS/age access.

All restores were isolated and temporary. No production data path, database, VM, CT, or running service was overwritten.

The durations below are observed component timings, not end-to-end RTOs. They exclude some operator, provisioning, service-startup and application-validation time. Repository or archive readability is also distinct from complete application recoverability.

## Summary

| Recovery class | Result | Notes |
| --- | --- | --- |
| Daisy Restic repositories | Component pass | All ten repositories were read and restored; application-level recovery remains in #576 and the Documents contract in #573 |
| Gitea archive and PostgreSQL | Component pass with bug | Remote SHA256, archives and database import passed; isolated service startup remains in #577 and local retention is broken in #572 |
| Whitelily archive/PostgreSQL | Component pass | Checksum, extraction and database import passed; isolated service startup remains in #577 |
| NixOS closures and VM boot | Component pass | Six production closures built and a Mimosa VM closure reached login; blank-machine installation remains in #578 |
| SOPS/age independent recovery | Pass | The authoritative 1Password copy was recovered into a clean temporary environment, matched `.sops.yaml`, and decrypted all 14 files |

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
| Documents | `de98383e` | non-sensitive canary restored with matching SHA-256 | backup 49 s; restore verified |

### Database integrity from Restic

Restored SQLite/PocketBase files were checked with `PRAGMA integrity_check`:

- Dashboard `db.sqlite`: `ok`
- Brand `auxiliary.db`: `ok`
- Brand `data.db`: `ok`
- OSS `auxiliary.db`: `ok`
- OSS `data.db`: `ok`

Documents persistence contract resolved in #573: generated PDFs, metadata and optional covers are durable data under `/opt/daisy-apps/documents/generated`. The production API and directory both contained zero artifacts, so the daily `0 B` snapshots were valid empty-state backups rather than missed executions. A non-sensitive canary was then backed up in snapshot `de98383e`, restored to `/tmp` with SHA-256 `845ce48fa06e9305f565cd5052dfc4b4a5bfc817d0bbe43a31fe9ec64a27219c`, and removed from both source and restore paths.

These checks prove repository accessibility and selected-file integrity. They do not prove that every application can start and serve correct data from its restored state; that acceptance gap is tracked by #576.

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

The database and archive were not started together as an isolated Gitea service, so filesystem/database coherence and application health remain to be validated in #577.

## Whitelily restore validation

Latest migration archive: `n8n_migration_20260719_000216.tar.gz`.

- SHA256 sidecar verification: pass
- archive extraction: pass
- expected artifacts present: migration config, SQL dump, README, environment inventory and application-data archive
- PostgreSQL restore into temporary database: pass
- public tables: 108
- workflow rows: 159
- temporary database and extracted data removed afterward

The two active backup timers report success. Their overlap should remain documented, but the migration archive is independently readable and its database import succeeds. Service startup and workflow loading against the restored state remain to be validated in #577.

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

This proves that the declared bootstrap closure can boot through the NixOS VM harness. The harness mounts the builder's Nix store, so it does not prove installation onto an empty disk after total host loss; that drill remains in #578. Boot under software TCG took several minutes because Magnolia does not expose KVM to this validation process.

## SOPS and recovery dependencies

The following encrypted files were decrypted to `/dev/null` successfully from Marigold without exposing values:

- `acacia.yaml`
- `camellia.yaml`
- `common.yaml`
- `daisy.yaml`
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

The authoritative recovery copy was then retrieved through a targeted read of the `sops-age-key` secure note in the `Personal` 1Password vault. In a clean temporary `HOME` with no inherited SOPS configuration:

- decryption failed before the recovered identity was supplied;
- the derived public recipient matched the shared recipient in `.sops.yaml`;
- all 14 encrypted YAML files decrypted to `/dev/null`;
- only filenames and pass/fail status were logged;
- the temporary private identity and recovery directory were removed and verified absent.

Result: independent 1Password recovery validated. The owner subsequently confirmed manual recovery from Proton Pass and from the encrypted KeePassXC/Google Drive copy documented in #597. The Drive copy is encrypted but remains cloud-colocated; no physical offline escrow was declared, and that residual risk was accepted when #597 was closed.

## Follow-ups

- #572 — fix Gitea local retention and notification ordering.
- #576 — validate application-level recovery for stateful Daisy services.
- #577 — boot isolated Gitea and Whitelily services from restored data.
- #578 — validate installation onto a blank machine from `infra`.
- #580 — automate repeatable non-destructive restore drills.

## Cleanup performed

- Temporary Restic restore directories removed from all CTs used for validation.
- Temporary PostgreSQL databases removed from Dandelion and Whitelily.
- Temporary extracted SQL/data directories removed.
- Temporary Magnolia VM disk, logs and detached worktrees removed.
- Temporary recovered age identity and isolated SOPS `HOME` removed.
- Production services were not stopped or modified.

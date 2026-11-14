# Inventaire de reprise de Poppy vers Daisy

Issue: [#464](http://host.tailnet.example:3000/jeremiealcaraz/infra/issues/464)

Date: 2026-07-08

## Purpose

`poppy` is dead. This document inventories the responsibilities that were declared for `poppy` so they can be intentionally restored, rebuilt, retired, or postponed before moving work to `daisy`.

This is an audit document only. Runtime cutovers were completed separately; the dead `pbs-poppy` cluster storage and backup job were removed under #472.

## Target operating model

- `daisy` is the preferred Proxmox VE application node.
- Restored/rebuilt application services should use dedicated lightweight LXC CTs.
- Inside CTs, prefer `process-compose` when possible.
- Use Podman/nerdctl only when already declared or technically required.
- Do not install application workloads directly on the `daisy` PVE host.
- No temporary PBS target is planned; `muscari` remains a Proxmox VE node.

## Current infrastructure facts

Observed during the audit:

- Proxmox nodes online: `muscari`, `crocus`, `daisy`, `iris`.
- `daisy` is online, ZFS-backed, and ready as an application target.
- `pbs-poppy` has been removed from cluster storage, and its obsolete all-VM backup job has been deleted.
- `ops/tailscale/services.json` has no active `svc:*` entry pointing to `poppy`; retired services are tracked in `removedServices` or historical documentation.

## Responsibility matrix

| Responsibility | Former endpoint / port | Declared runtime source | Data / backup source | Target recommendation | Priority | Next action |
| --- | --- | --- | --- | --- | --- | --- |
| PBS datastore `capsule` | former `pbs-poppy`, old `poppy:8007` / `192.0.2.10:8007` | `hosts/poppy/README.md`, `hosts/poppy/inventory.yaml`, `hosts/poppy/scripts/sync-capsule.sh` | Historical PBS datastore `/backup-disk`; former Google Drive sync `gdrive_capsule:proxmox` | **Retired without replacement PBS; recovery now uses declarative rebuilds and application/data backups** | Retired | #472/#473/#474 |
| Garage S3 | `svc:s3 -> poppy:3900`, former `svc:garage -> poppy:3900`, admin `3903` | `hosts/poppy/apps/garage/`, `garage.service`, `garage-bootstrap.sh` | `/opt/daisy-apps/garage/data`; restic `rclone:gdrive_capsule:garage`; automatic Daisy timer `garage-restic-backup.timer` on `lotus` | **Restored on `daisy` CT 120 `lotus`; `svc:s3` cut over; `svc:garage` retired; backups re-enabled** | P0 | #476/#478/#481/#484 |
| Memos | `svc:memos -> poppy:5230` | `hosts/poppy/apps/memos/`, `memos.service`, pinned `MEMOS_IMAGE` | `/opt/daisy-apps/memos/data`; restic `rclone:gdrive_capsule:memos`; automatic Daisy timer `memos-restic-backup.timer` on `violet` | **Restored on `daisy` CT 121 `violet`; `svc:memos` cut over; backups re-enabled** | P1 | #480/#481/#484 |
| Twenty | `svc:twenty -> gardenia:3000` | `hosts/poppy/apps/twenty/`, `twenty.service`; restored declaration in `hosts/gardenia/services/twenty/` | Transaction-safe backup source `/opt/daisy-apps/twenty/backup-source` built from PostgreSQL dump plus server local-storage; restic `rclone:gdrive_capsule:twenty`; automatic Daisy timer `twenty-restic-backup.timer` on `gardenia`; Garage bucket `twenty` | **Restored on `daisy` CT 126 `gardenia`; `svc:twenty` cut over; backups re-enabled and hardened** | P1 | #491/#495 |
| Inspiration | `svc:inspiration -> zinnia:3005` | `hosts/poppy/apps/inspiration/`, `inspiration.service`, pinned `INSPIRATION_IMAGE`; restored declaration in `hosts/zinnia/services/inspiration/` now runs native Node.js | `/opt/daisy-apps/inspiration`; restic `rclone:gdrive_capsule:inspiration`; automatic Daisy timer `inspiration-restic-backup.timer` on `zinnia`; Garage bucket `inspiration` | **Restored on `daisy` CT 122 `zinnia`; `svc:inspiration` cut over; backups re-enabled; #507 migrated runtime to native Node and purged Podman** | P1 | #483/#484/#507 |
| Imagia | `svc:imagia -> dahlia:3006` | `hosts/poppy/apps/imagia/`, `imagia.service`, pinned `IMAGIA_IMAGE`; restored declaration in `hosts/dahlia/services/imagia/` now runs native Node.js | `/opt/daisy-apps/imagia/.local`; restic `rclone:gdrive_capsule:imagia`; automatic Daisy timer `imagia-restic-backup.timer` on `dahlia`; Garage bucket `imagia` | **Restored on `daisy` CT 123 `dahlia`; `svc:imagia` cut over; backups re-enabled; #507 migrated runtime to native Node and purged Podman** | P1 | #487/#507 |
| Brand | `svc:brand -> peony:3006` | `hosts/poppy/apps/brand/`, `brand.service`, pinned `BRAND_IMAGE`; restored declaration in `hosts/peony/services/brand/` | `/opt/daisy-apps/brand`; restic `rclone:gdrive_capsule:brand`; automatic Daisy timer `brand-restic-backup.timer` on `peony`; Garage bucket `brand` | **Restored on `daisy` CT 124 `peony`; `svc:brand` cut over; backups re-enabled** | P2 | #488 |
| Dashboard | `svc:dashboard -> freesia:7575` (`tls-terminated-tcp`) | `hosts/poppy/apps/dashboard/`, `dashboard.service`, pinned `DASHBOARD_IMAGE`; restored declaration in `hosts/freesia/services/dashboard/` | `/opt/daisy-apps/dashboard/appdata`; restic `rclone:gdrive_capsule:dashboard`; automatic Daisy timer `dashboard-restic-backup.timer` on `freesia` | **Restored on `daisy` CT 125 `freesia`; `svc:dashboard` cut over; backups re-enabled** | P2 | #489 |
| OSS Observatory | `svc:oss -> cosmos:3010`, `svc:oss-ops -> cosmos:8788` | `hosts/poppy/apps/oss/`, `oss.service`, pinned `OSS_IMAGE`; restored declaration in `hosts/cosmos/services/oss/` | `/opt/daisy-apps/oss/data`; restic `rclone:gdrive_capsule:oss`; automatic Daisy timer `oss-restic-backup.timer` on `cosmos` | **UI restored on `daisy` CT 127 `cosmos`; `svc:oss` cut over; `svc:oss-ops` restored as native CT service after old sidecar caused crun/kernel hang** | P2 | #492/#496 |
| Content service | `svc:content -> azalea:3011` | `hosts/poppy/apps/content/`, `content.service`, publish scripts/timer; restored declaration in `hosts/azalea/services/content/` | Git-backed `j12z-content`; generated serve root/state under `/opt/daisy-apps/content`; automatic Daisy timer `content-restic-backup.timer` on `azalea` | **Restored on `daisy` CT 128 `azalea`; `svc:content` cut over; publish timer and backups enabled** | P2 | #493 |
| Documents service | `svc:documents -> lily:3013` | `hosts/poppy/apps/documents/`, `documents.service`, pinned `DOCUMENTS_IMAGE`; restored declaration in `hosts/lily/services/documents/` now runs native Node.js | Generated artifacts under `/opt/daisy-apps/documents/generated`; automatic Daisy timer `documents-restic-backup.timer` on `lily` | **Restored on `daisy` CT 129 `lily`; `svc:documents` cut over; #498 published fixed registry image; #506 migrated runtime to native Node and purged Podman from Lily** | P2 | #494/#498/#506 |
| Mimifit signed URL resolver | former `svc:mimifit-resolver -> poppy:8787` | `hosts/poppy/apps/mimifit-signed-url-resolver/`, `mimifit-signed-url-resolver.service` | Stateless resolver for Garage bucket access; secrets/env from templates | **Retired from the active service registry; keep this inventory as historical recovery documentation in case MimiFit needs it later.** | Retired | Document only |
| Garage website endpoints | former `svc:brand-assets -> poppy:3902`, `svc:j12z-assets -> poppy:3902`; now `root@lotus:3902` | Garage bucket website endpoints (`brand-assets`, `j12z-assets`) | Garage data is restored on `lotus`; the hostnames remain canonical credentialless read URLs inside the tailnet, and `j12z-assets` is also the upstream Host selector for `assets.jeremiealcaraz.com` | **Cut over to Daisy/Lotus. Canonical authenticated S3 API remains `svc:s3`; endpoint roles are defined in `docs/reference/garage-endpoint-policy.md`.** | Done | #497/#603 |
| High-capacity Gitea runner | label `large-runner`, former runner name `poppy-large-runner`; target runner `daisy-large-runner` on `tulip` | `hosts/poppy/runners/gitea-large-runner/`; Daisy native target in `hosts/tulip/services/gitea-large-runner/` | Runner state under `/root/runners/gitea-large-runner`; registration secret not in repo | Recreate on dedicated Daisy CT `tulip` with native `act_runner:host`; do not use nested Podman runner in LXC; blocked pending Daisy reboot after D-state safety stop | P2 | #499 |
| Poppy apply/deploy machinery | `just poppy-dry-run`, `just poppy-apply`, `scripts/poppy/apply-from-magnolia.sh` | `hosts/poppy/bootstrap/apply-remote.sh`, `hosts/poppy/systemd/*`, `hosts/poppy/apps/*` | Repo is source of truth; secrets via SOPS | Do not reuse as-is for `daisy`; extract patterns into app-CT deployment model | P1 | #466 |
| Node monitoring | `poppy:9100` | Debian package `prometheus-node-exporter`; historical Myosotis scrape target | no durable app data | Replace with per-node/CT monitoring and explicit `hosts/myosotis/monitoring-targets.nix` enrollment as services are rebuilt | P2 | #466/#467 |

## Tailscale services still pointing at `poppy`

Read-only audit from `ops/tailscale/services.json`:

| Service | Current target | Notes |
| --- | --- | --- |
| `svc:memos` | `root@violet:5230` | restored and cut over in #480/#481 |
| `svc:twenty` | `root@gardenia:3000` | restored and cut over in #491 |
| `svc:mimifit-resolver` | retired | removed from the active service registry; historical documentation only |
| `svc:inspiration` | `root@zinnia:3005` | restored and cut over in #483 |
| `svc:imagia` | `root@dahlia:3006` | restored and cut over in #487 |
| `svc:s3` | `root@lotus:3900` | canonical Garage/S3 endpoint restored in #476/#478 |
| `svc:brand` | `root@peony:3006` | restored and cut over in #488 |
| `svc:oss` | `root@cosmos:3010` | restored and cut over in #492 |
| `svc:oss-ops` | `root@cosmos:8788` | ops/admin companion for OSS; restored safely in #496 |
| `svc:garage` | retired | overlaps with canonical `svc:s3`; do not restore unless a real consumer appears |
| `svc:content` | `root@azalea:3011` | restored and cut over in #493 |
| `svc:brand-assets` | `root@lotus:3902` | canonical tailnet website endpoint for credentialless reads from the Garage `brand` bucket; cut over in #497 |
| `svc:j12z-assets` | `root@lotus:3902` | canonical tailnet website endpoint for the Garage `j12z-assets` bucket and upstream Host selector for the public J12Z origin; cut over in #497/#603 |
| `svc:dashboard` | `root@freesia:7575` | restored and cut over in #489; mode `tls-terminated-tcp` |
| `svc:documents` | `root@lily:3013` | restored and cut over in #494; image registry cleanup in #498 |

Do not change active replacement entries until the corresponding replacement service is live and smoke-tested. Use the repository Tailscale golden path (`just ts-service-add ...`) for each cutover. `brand-assets` and `j12z-assets` are no longer Poppy services: #497 moved them to Lotus because Garage bucket website access is hostname-based. Public J12Z consumers now use `assets.jeremiealcaraz.com`; the internal `j12z-assets` hostname remains the tailnet read URL and proxy Host selector. See `docs/reference/garage-endpoint-policy.md`. `mimifit-resolver` is tombstoned in `removedServices` and remains historical documentation only.

## Backup and restore sources

Canonical restic repos declared in `hosts/poppy/BACKUP_MATRIX.md` and scripts:

- `rclone:gdrive_capsule:garage`
- `rclone:gdrive_capsule:memos`
- `rclone:gdrive_capsule:inspiration`
- `rclone:gdrive_capsule:twenty`
- `rclone:gdrive_capsule:imagia`
- `rclone:gdrive_capsule:brand`
- `rclone:gdrive_capsule:dashboard`
- `rclone:gdrive_capsule:oss`

Important restore ordering:

1. Restore/rebuild Garage first for S3-backed apps.
2. Restore app-local state per service.
3. Smoke-test internally on `daisy`/CT target.
4. Cut over Tailscale service.
5. Then enable backup timers for the rebuilt target. Garage, Memos, Inspiration, Imagia, Brand, Dashboard, Twenty, and OSS UI are already covered by Daisy restic timers from #484/#487/#488/#489/#491/#492. Twenty backups were hardened with a PostgreSQL dump source in #495.

## Proposed restore waves

| Wave | Scope | Why |
| --- | --- | --- |
| Wave 0 | Retire dead `pbs-poppy` references without replacement | Declarative and application backups must be validated through restore tests |
| Wave 1 | Garage/S3 and minimum S3 aliases | Many apps depend on Garage buckets |
| Wave 2 | Core user-facing apps: Memos, Twenty, Inspiration, Imagia | Memos, Twenty, Inspiration, and Imagia restored |
| Wave 3 | Brand, Dashboard, OSS | Brand, Dashboard, OSS UI, and OSS ops bridge restored; Mimifit resolver intentionally not restored |
| Wave 4 | Content, Documents | Content and Documents restored on dedicated Daisy CTs |
| Cleanup | `mimifit-resolver` | Asset aliases were cut over to Lotus in #497; Mimifit resolver is retired from the active registry and kept only as historical documentation |

## Open decisions for the next issue

These should be answered in #466 before implementation:

1. Should Garage get its own CT and expose S3 to sibling CTs via Tailscale/bridge, or should each app receive only public S3 access?
2. Which services are mandatory to bring back first: Memos, Twenty, Inspiration, Imagia, or another one?
3. The high-capacity Gitea runner should move to `daisy` as dedicated CT `tulip`, using native `act_runner:host`; final apply is blocked until a planned Daisy reboot clears D-state tasks from the rejected nested-container attempt.
4. Which flower hostnames should be used for `content` and `documents` CTs?
5. Which per-CT resource defaults should be used for small services: start at 1 vCPU / 512MB, or 1 vCPU / 1GB?

## Validation performed

- Inspected `hosts/poppy/apps/README.md`.
- Inspected `hosts/poppy/inventory.yaml`.
- Inspected `hosts/poppy/BACKUP_MATRIX.md`.
- Listed `hosts/poppy/apps/*` runtime declarations.
- Listed `hosts/poppy/systemd/*` units.
- Listed `hosts/poppy/scripts/*` and `hosts/poppy/scripts/restic/*`.
- Inspected `ops/tailscale/services.json` for targets still pointing at `poppy`.
- Confirmed via Proxmox API that `daisy` is online; #472 later removed the dead `pbs-poppy` storage and backup job.

No secrets were read or copied into this document.

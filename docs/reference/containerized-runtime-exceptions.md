# Exceptions de runtime conteneurisé sur Daisy

Daisy's default direction is to run restored app workloads in dedicated lightweight LXC CTs and to prefer native binaries, native Node.js, `process-compose.yml`, and systemd where that gives a simpler and safer runtime.

This does **not** mean every service must be migrated away from containers. A service can remain containerized when containers are the upstream-supported contract, when the service is foundational, or when native migration would increase operational risk.

The canonical declarations for the three stateful exceptions are now owned by `hosts/lotus/services/garage/`, `hosts/freesia/services/dashboard/`, and `hosts/gardenia/services/twenty/`. Daisy retains only hypervisor-level inventory and compatibility entrypoints.

## Rules

- Keep the `daisy` Proxmox host clean: app workloads belong in dedicated CTs, never directly on the PVE host.
- Prefer native runtimes only when the upstream/runtime contract is clean and reproducible.
- Do not replace an upstream container contract with a locally reverse-engineered runtime unless the benefit is clear.
- Keep containerized exceptions isolated to their own CT whenever practical.
- Keep image references pinned by digest for application containers.
- Preserve existing Tailscale `svc:*` endpoints unless a separate issue explicitly changes routing.
- Treat stateful database/queue stacks as dedicated migrations, not opportunistic cleanup.

## Current accepted exceptions

| Service | CT | Runtime | Decision | Why | Revisit trigger |
| --- | --- | --- | --- | --- | --- |
| Garage/S3 | `lotus` | Podman | Keep containerized for now | Garage is foundational storage for other Daisy apps and asset aliases. The current restore is healthy, versioned, and isolated. Touching it should happen only as a dedicated storage migration, not as part of broad runtime cleanup. | A dedicated Garage-native task with tested backup/restore, S3 API, website endpoint, and bucket compatibility validation. |
| Dashboard/Homarr | `freesia` | Podman | Keep containerized after #509 | Official Homarr docs recommend Docker/Compose. Native release tarballs exist, but running them directly would require locally recreating Node/nginx/Redis/migration/`/appdata` entrypoint orchestration. #525 upgraded the accepted exception to upstream Homarr `v1.70.0` pinned by digest. | Homarr documents a first-class Linux/native install path, or the dashboard is replaced with a simpler native app. |
| Twenty CRM | `gardenia` | Podman Compose plus local proxy | Defer to dedicated migration | Twenty is a multi-service app with Postgres, Redis, server/worker behavior, persistent volumes, and backup semantics. It is not a small single-process app migration. | A separate Twenty migration issue with database dump/restore, server local-storage handling, rollback, and extended validation. |

## Not yet final exceptions

Some Daisy services are still under evaluation and should not be treated as accepted long-term exceptions yet:

- `cosmos` / OSS UI: migrated to native Node.js + PocketBase in #527; the native ops bridge was preserved and Podman/Buildah/crun were purged.
- `azalea` / Content-KiwiFS: migrated to native KiwiFS binary in #528; Podman/Buildah/crun were purged after the publish flow and public endpoints validated.
- `violet` / Memos: currently restored and healthy in Podman; evaluate separately if desired after higher-priority Daisy runtime work.

## Twenty migration strategy

If Twenty is migrated later, treat it as a dedicated project with its own issue, backup gate, and rollback plan.

Recommended phases:

1. **Read-only inventory**
   - capture current image digests and `podman-compose` config;
   - list volumes `twenty_twenty-db-data` and `twenty_twenty-server-data`;
   - confirm `twenty-restic-backup.timer` and the latest transaction-safe snapshot.
2. **Backup gate**
   - run or verify `prepare-backup-source.sh`;
   - ensure a fresh PostgreSQL custom dump and server local-storage copy exist;
   - record rollback image references and volume names.
3. **Native feasibility check**
   - verify whether Twenty publishes a supported native/server package contract;
   - identify required Node/Yarn/Pnpm version, worker process, DB migrations, Redis, and environment variables;
   - decide whether native runtime actually reduces risk compared with the current container stack.
4. **Staged migration only if clean**
   - provision native Postgres/Redis or documented equivalents;
   - restore DB dump into a new local data directory;
   - run Twenty server/worker under systemd or `process-compose`;
   - keep `svc:twenty` unchanged and switch only after local health passes.
5. **Rollback**
   - keep the current Podman Compose config and volumes intact until the native stack passes local, public, and backup validation;
   - roll back by restoring the old `twenty.service` / `twenty-proxy.service` and container stack.

Do not restart or mutate `gardenia` only to write this strategy. The runbook notes that Twenty/Gardenia may be intentionally paused; respect that operational state unless a later task explicitly asks to operate on the CT.

## Validation checklist for this document

- `rg -n "containerized|exception|Homarr|Twenty|Garage|freesia|gardenia|lotus" docs/reference docs/guides hosts/daisy _factory/epic-daisy-native-runtime-migration`
- `just daisy-app-check dashboard freesia` for the live accepted Homarr exception.
- No Tailscale service changes and no Gardenia mutation are required.

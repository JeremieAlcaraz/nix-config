# Runbook — Anemone

## Purpose

Operate CT132 as the dedicated MimiFit PocketBase host without mixing the Daisy hypervisor, Anemone guest and MimiFit workload declarations.

## Runtime contract

- CT132 runs on Proxmox node `daisy`.
- Resources: 2 vCPU, 2048 MiB RAM, 2048 MiB swap, sparse 100 GiB ZFS rootfs.
- SSH access is Tailscale-only.
- PocketBase `0.39.9` runs natively as `mimifit-pocketbase.service`.
- PocketBase user: non-login `mimifit`; bind: `127.0.0.1:8090`.
- PocketBase endpoint: `https://host.tailnet.example/` via `svc:mimifit-pocketbase`.
- Persistent data: `/var/lib/mimifit/pb_data`.
- The production review-first assistant runs as isolated Pi service `mimifit-pi-web-canary.service` during the #205 stability window.
- Production Pi user/state: `mimifit-pi-web-canary`, bind `127.0.0.1:8093`, state `/var/lib/mimifit-pi-web-canary/agent`.
- Assistant endpoint: `https://host.tailnet.example/` via `svc:mimifit-assistant` targeting port `8093`.
- Legacy rollback: stopped `mimifit-assistant.service` on `127.0.0.1:8091`, with `/opt/mimifit-assistant/current` and its root-only environment preserved.
- Assistant persistent data: none; durable proposals remain in PocketBase.
- The static web dashboard is served by the Debian `caddy` package as `caddy.service`.
- Web user: non-login `caddy`; bind: `127.0.0.1:8092`.
- Web endpoint: `https://host.tailnet.example/` via `svc:mimifit-web`.
- Web releases: `/opt/mimifit-web/releases/<release-id>` with atomic `current` symlink.
- Web persistent data: none; static bundle only, built with build-time-only PocketBase/assistant URLs.
- Docker, Podman, containerd and nested OCI runtimes are forbidden.

## Deploy or converge

Review the read-only plan:

```bash
just anemone-apply
```

Apply only after explicit approval:

```bash
just anemone-apply apply
```

The PocketBase apply flow verifies the pinned MimiFit Git commit and PocketBase Linux checksum, stages an immutable release, applies migrations explicitly, switches `/opt/mimifit/current` atomically, enables systemd and validates local health.

A repeated PocketBase apply preserves `pb_data`. Before changing its stateful release, the flow starts the encrypted backup service and requires a fresh successful snapshot ID before candidate installation or migration.

Review the assistant plans independently:

```bash
just anemone-assistant-secrets
just anemone-assistant-apply
```

Before the assistant can create durable proposals, review the PocketBase release plan. The pinned source includes the proposal and custom-catalogue migrations required by the assistant. Applying it triggers the existing fresh encrypted backup gate before any migration:

```bash
just anemone-apply
# apply only after the separate PocketBase migration approval
just anemone-apply apply
```

After the exact assistant secret confirmation has been approved, converge the root-only environment and release:

```bash
just anemone-assistant-secrets prepare MIMIFIT-ASSISTANT-PROD
just anemone-assistant-secrets apply MIMIFIT-ASSISTANT-PROD
just anemone-assistant-apply apply
```

The assistant flow archives the exact source commit, installs the locked pnpm graph, builds and whitelists compiled production assets, verifies the official Node.js archive checksum, switches only `/opt/mimifit-assistant/current`, and validates both assistant and PocketBase health. It never migrates or restarts PocketBase.

Review the static web dashboard plan independently:

```bash
just anemone-web-apply
```

Apply only after explicit approval:

```bash
just anemone-web-apply apply
```

The web flow archives the exact source commit, installs the locked pnpm graph, builds the Vite production bundle with build-time-only `VITE_POCKETBASE_URL`/`VITE_MIMIFIT_ASSISTANT_URL`/`VITE_MIMIFIT_DEMO_MODE=false` configuration, scans the bundle for credential-like material, ensures the pinned Debian `caddy` package, switches only `/opt/mimifit-web/current`, installs the declarative Caddyfile and validates web, PocketBase and assistant health. It never migrates or restarts PocketBase or the assistant.

## Verify

```bash
just anemone-check
```

Expected results:

- placement, resources, OS and Tailscale identities match inventory;
- `mimifit-pocketbase.service` is enabled and active as user `mimifit`;
- `mimifit-assistant.service` is enabled and active as user `mimifit-assistant`;
- both `/api/health` and assistant `/health` return HTTP 200 locally;
- only `127.0.0.1:8090` and `127.0.0.1:8091` listen;
- the #145 migration is applied exactly once;
- no test fixture migration exists;
- at least one approved application user and one non-installer recovery superuser exist;
- the transient `__pbinstaller@example.com` account does not exist;
- `svc:mimifit-pocketbase` targets `http://127.0.0.1:8090`;
- `svc:mimifit-assistant` targets `http://127.0.0.1:8093`;
- `svc:mimifit-web` targets `http://127.0.0.1:8092`;
- no Tailscale Funnel or OCI runtime exists;
- the encrypted Restic timer is enabled and active;
- the latest off-host snapshot is less than 36 hours old and matches the recorded success marker.

## Logs

```bash
tailscale ssh root@anemone 'journalctl -u mimifit-pocketbase.service -n 100 --no-pager'
tailscale ssh root@anemone 'journalctl -u mimifit-assistant.service -n 100 --no-pager'
tailscale ssh root@anemone 'journalctl -u caddy.service -n 100 --no-pager'
just anemone-assistant-diagnose
```

Logs must not contain passwords, PocketBase tokens or provider keys.

## Restart validation

```bash
tailscale ssh root@anemone 'systemctl restart mimifit-pocketbase.service'
just anemone-check
```

Assistant-only restart and failure-boundary validation:

```bash
tailscale ssh root@anemone 'systemctl restart mimifit-assistant.service'
just anemone-assistant-check
tailscale ssh root@anemone 'systemctl stop mimifit-assistant.service && curl -fsS http://127.0.0.1:8090/api/health'
tailscale ssh root@anemone 'systemctl start mimifit-assistant.service'
```

Web-only restart validation:

```bash
tailscale ssh root@anemone 'systemctl restart caddy.service'
just anemone-web-check
```

For a CT reboot:

```bash
ssh root@daisy 'pct reboot 132'
# wait for Tailscale SSH, then:
just anemone-check
```

## Rollback

The active release is an atomic symlink:

```text
/opt/mimifit/current -> /opt/mimifit/releases/<release-id>
```

If candidate startup or health fails, `apply.sh` restores the previous symlink and restarts the previous service automatically when one exists.

Manual rollback using the verified backup contract:

1. stop `mimifit-pocketbase.service`;
2. verify or restore the compatible `pb_data` snapshot;
3. point `/opt/mimifit/current` to the previous release;
4. restart the service;
5. run `just anemone-check`.

Never delete or replace `/var/lib/mimifit/pb_data` implicitly.

### Assistant rollback

The assistant is stateless and has an independent symlink:

```text
/opt/mimifit-assistant/current -> /opt/mimifit-assistant/releases/<release-id>
```

A failed candidate automatically restores the previous assistant symlink. Manual rollback stops only `mimifit-assistant.service`, selects a previously verified assistant release, restarts that service, and runs `just anemone-assistant-check`. PocketBase and `pb_data` must remain untouched.

### Web rollback

The web dashboard is stateless and has an independent symlink:

```text
/opt/mimifit-web/current -> /opt/mimifit-web/releases/<release-id>
```

A failed candidate automatically restores the previous web symlink and the previous `Caddyfile`. Manual rollback selects a previously verified web release, points the symlink at it, restarts `caddy.service`, and runs `just anemone-web-check`. PocketBase, the assistant and their persistent data must remain untouched.

### Private endpoint rollback

Drain and remove only the MimiFit service endpoint, never the complete Serve
configuration:

```bash
just ts-service-drain mimifit-pocketbase root@anemone
just ts-service-drain mimifit-pocketbase root@anemone apply
just ts-service-drain mimifit-assistant root@anemone
just ts-service-drain mimifit-assistant root@anemone apply
just ts-service-drain mimifit-web root@anemone
just ts-service-drain mimifit-web root@anemone apply
```

PocketBase remains healthy on loopback. Restore the declaration only through:

```bash
just ts-service-add mimifit-pocketbase root@anemone 8090 tag:newmachine
just ts-service-add mimifit-assistant root@anemone 8091 tag:newmachine
just ts-service-add mimifit-web root@anemone 8092 tag:newmachine
just anemone-check
```

Do not use `tailscale serve reset`, `tailscale up --reset` or Funnel.

## Backup and restore

```bash
just anemone-backup-setup                 # read-only plan
just anemone-backup-setup apply anemone   # converge credentials and units
just anemone-backup-now anemone           # explicit snapshot
just anemone-restore-smoke                 # read-only plan
just anemone-restore-smoke apply anemone   # isolated rehearsal
```

The daily timer retains 7 daily and 4 weekly encrypted snapshots off the CT. The restore smoke validates every restored file and SQLite fact, starts a temporary loopback-only PocketBase, and confirms the production PID, release and database inode remain unchanged. Production replacement is intentionally manual and requires separate explicit approval.

See `services/mimifit/backup/README.md` for the complete contract.

## Destruction

Deleting CT132, releases or data requires a dedicated operation, a verified backup and explicit user approval.

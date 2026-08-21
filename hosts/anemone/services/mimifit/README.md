# MimiFit

MimiFit is the private native PocketBase workload assigned to the dedicated `anemone` LXC host.

## Runtime

- PocketBase: `0.39.9`, Linux AMD64 archive pinned by checksum
- Source commit: `3d901d5c4b2daa5ea811e55899f19f7acf9af428`
- Service: `mimifit-pocketbase.service`
- User: dedicated non-login `mimifit` account
- Bind: `127.0.0.1:8090` only
- Private endpoint: `https://host.tailnet.example/`
- Tailscale service: `svc:mimifit-pocketbase` on HTTPS 443, proxied to loopback
- Releases: `/opt/mimifit/releases/<source>-pb<version>`
- Active release: `/opt/mimifit/current`
- Persistent data: `/var/lib/mimifit/pb_data`
- Migrations: explicit apply with `--automigrate=false`

The review-first assistant is a second isolated native runtime. The production Telegram bridge is the separately declared `pi-telegram-channel` workload on Anemone: one daemon owns the bot poller and supervises one isolated Pi worker. Its token, owner authentication and mutable sessions remain under root-owned `/etc/pi-telegram-channel` and `/var/lib/pi-telegram-channel`; they are never copied into Web state or Git.

The issue #204 Web canary is declared under `services/mimifit/pi-web-canary`. It binds only to `127.0.0.1:8093`, uses its own user and `/var/lib/mimifit-pi-web-canary/agent`, and loads the shared `.pi/extensions/mimifit` plus `@mimifit/assistant-core`. Issue #205 promotes that validated immutable runtime behind `svc:mimifit-assistant`; the legacy `custom-ai-sdk` service is then stopped but its unit, root-only environment and release stay available for immediate route rollback during the stability window.

Assistant runtime details:

- Source commit: pinned independently in `assistant-release.conf`
- Runtime: official Node.js Linux x64 archive pinned by SHA-256
- Service: `mimifit-assistant.service`
- User: dedicated non-login `mimifit-assistant` account
- Bind: `127.0.0.1:8091` only
- Private endpoint: `https://host.tailnet.example/`
- Tailscale service: `svc:mimifit-assistant` on HTTPS 443, proxied to loopback
- Releases: `/opt/mimifit-assistant/releases/<source>-node<version>`
- Active release: `/opt/mimifit-assistant/current`
- Runtime environment: `/etc/mimifit-assistant/assistant.env` (`root:root`, `0600`)
- Persistent state: none; proposals and canonical records remain in PocketBase

The Proxmox LXC is the only container boundary. Docker, Podman, containerd and other nested OCI runtimes are forbidden.

## Deployment

```bash
just anemone-apply                 # PocketBase read-only dry-run
just anemone-apply apply           # explicit PocketBase convergence
just anemone-assistant-secrets     # assistant secret dry-run
just anemone-assistant-apply       # assistant release dry-run
just anemone-assistant-check       # assistant-only verification
just anemone-pi-web-canary-stage   # canary dry-run; stage is explicit
just anemone-pi-web-canary-cutover # start/rollback dry-run; exact confirmation required
just anemone-check                 # complete host and workload verification
```

The apply flow downloads and verifies the official PocketBase archive, extracts the reviewed MimiFit migrations and hooks from the pinned Git commit, stages an immutable release, applies migrations, atomically switches `current`, and enables systemd.

PocketBase settings are encrypted at rest using the 32-character key named by
`--encryptionEnv=MIMIFIT_POCKETBASE_ENCRYPTION_KEY`. The service reads only that
key from `/etc/mimifit/pocketbase-encryption.env`; Garage credentials remain in
the root-only `/root/.config/mimifit/pocketbase-s3.env` and are used only by the
guarded settings convergence script.

Production S3 preparation order for #168:

```bash
just garage-mimifit-pocketbase-prod
just anemone-mimifit-s3-secrets
just anemone-apply
just anemone-mimifit-s3-config
```

The corresponding `apply` modes require the exact confirmation
`MIMIFIT-POCKETBASE-PROD`. The sequence is bucket/key creation, SOPS preparation
and secret transfer, release/schema deployment, then encrypted PocketBase S3
settings convergence. Personal data and media remain outside this workflow.

Repeated PocketBase applies preserve `pb_data`. A PocketBase release change with persistent state first requires `mimifit-restic-backup.service` to create and record a fresh encrypted off-host snapshot; deployment stops before candidate installation or migration if that backup fails.

PocketBase must first run the source release containing migrations `1785167753_workout_ai_proposals.js` and `1785167754_catalog_ai_proposals.js`; otherwise authenticated assistant tool calls fail closed because no durable proposal route exists. Promoting that PocketBase release uses the normal fresh encrypted backup gate before migration.

The assistant has its own apply and rollback path. Its release is built from the exact pnpm lockfile, contains only compiled production files and dependencies, and embeds a checksum-verified Node.js runtime. Switching or rolling back the assistant does not migrate, stop or restart PocketBase. Missing provider configuration makes the assistant fail closed.

## Provider and data boundary

The OpenAI credential is stored only in the SOPS-encrypted MimiFit workload manifest and rendered atomically to the root-only assistant environment. It never enters Git plaintext, browser assets, command arguments, health responses or logs. The provider receives only the bounded owner-scoped context selected by the application adapter. Prompts are not persisted by the infrastructure layer; durable proposal records retain bounded operations and human diffs according to the PocketBase application contract.

The assistant uses the stateless Chat Completions API surface rather than provider-side response storage. OpenAI's current data-control documentation states that Chat Completions API data is not used for training, has up to 30 days of abuse-monitoring retention by default, and has no application-state retention except documented exceptions. This deployment does not claim Zero Data Retention or Modified Abuse Monitoring; either would require separate provider approval and evidence.

The assistant retains no local application state. Stopping it leaves PocketBase, analytics and manual workout CRUD available. `disabled` mode remains a supported failure boundary for provider-independent health validation.

## Recovery contract

PocketBase is installed with the #145 single-user authorization migration. Before the approved personal-data cutover, a sealed `bootstrap-disabled@example.invalid` superuser prevented PocketBase from emitting installer tokens. Production now contains the approved application and recovery identities; convergence accepts that promoted state while still requiring at least one non-installer superuser and rejecting `__pbinstaller@example.com`. The private Tailscale publication exposes no records without PocketBase authentication.

`inventory.yaml` declares the encrypted Restic backup as required and configured. Daily snapshots are retained for 7 days and 4 weeks in the dedicated off-CT `gdrive_capsule:mimifit` repository. Restore rehearsals remain isolated and never replace production data. PocketBase
metadata recovery and Garage object recovery are certified independently because
PocketBase backup ZIPs exclude files stored in S3.

## Private Tailscale publication

The Android production transport reaches PocketBase only through the declared
`svc:mimifit-pocketbase` Tailscale Service. Web and Telegram assistant clients reach the separate `svc:mimifit-assistant` endpoint. Tailscale terminates HTTPS 443 and
proxies to `http://127.0.0.1:8090`; PocketBase never binds a LAN, Tailnet or
public interface. The service is declared in `ops/tailscale/services.json` and
must be converged only through `just ts-service-add`.

The assistant service must be added only through the repository golden path:

```bash
just ts-service-add mimifit-assistant root@anemone 8091 tag:newmachine
```

Verification:

```bash
just ts-policy-sync
just anemone-check
tailscale ping -c 1 host.tailnet.example
curl -fsS https://host.tailnet.example/api/health
```

Targeted rollback drains the service and removes only its HTTPS endpoint; it
must never use `tailscale serve reset` because that could remove unrelated
services. PocketBase and `/var/lib/mimifit/pb_data` remain running and unchanged.

See [`backup/README.md`](./backup/README.md) for backup, restore and recovery operations and [`../../runbook.md`](../../runbook.md) for runtime rollback.

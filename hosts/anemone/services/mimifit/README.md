# MimiFit native workload on Anemone

Anemone hosts three private loopback services:

- PocketBase: `127.0.0.1:8090`, published as `svc:mimifit-pocketbase`;
- Pi Web assistant: `127.0.0.1:8093`, published as `svc:mimifit-assistant`;
- static Web dashboard: `127.0.0.1:8092`, published as `svc:mimifit-web`.

The production assistant declaration lives in `pi-web/`. It runs `mimifit-pi-web.service` under a non-login `mimifit-pi-web` user, keeps mutable Pi state under `/var/lib/mimifit-pi-web/agent`, loads the product-owned `.pi/extensions/mimifit` and uses systemd `LoadCredential` for the Clover provider key. Web and Telegram use separate users, state, profiles and conversations.

Pi is the only MimiFit model/tool runtime. AI SDK remains only the browser stream protocol boundary. The former application-owned OpenAI service, secret and release layout are intentionally absent.

## Commands

```bash
just anemone-apply
just anemone-pi-web-stage
just anemone-pi-web-build
just anemone-pi-web-apply
just anemone-pi-web-check
just anemone-pi-web-smoke
just anemone-web-apply
just anemone-web-check
just anemone-check
```

All apply operations are dry-run or confirmation-gated. Pi Web staging keeps the active service available; a shared host lock serializes stage/apply/rollback, and armed recovery evidence blocks further staging. Apply preserves session state and rolls back release/configuration on failed health checks. PocketBase migrations and backup operations remain separate. The Pi Web live smoke never confirms a proposal: it queries, creates a temporary pending proposal, proves zero canonical writes, rejects it and replays rejection.

The static Web bundle contains only public service origins. PocketBase settings encryption, S3 credentials and Restic credentials remain SOPS-encrypted and are rendered only by their dedicated scripts.

Never use `tailscale serve reset`; change only the named `svc:*` route through the repository scripts.

# MimiFit Pi Web production runtime

Final owner-scoped Web assistant for issue #205.

- Service/user: `mimifit-pi-web.service` / `mimifit-pi-web`
- Bind: `127.0.0.1:8093`
- Private publication: `svc:mimifit-assistant`
- Immutable releases: `/opt/mimifit-pi-web/releases/<source>-node<version>`
- Mutable Web-only state: `/var/lib/mimifit-pi-web/agent`
- Config: `/etc/mimifit-pi-web/runtime.env`
- Provider credential: systemd `LoadCredential` using the existing Clover key

The host accepts only `MIMIFIT_ASSISTANT_RUNTIME=pi`. AI SDK remains the `UIMessageStream` transport boundary and does not own a model/tool loop. The seven product tools are loaded from `.pi/extensions/mimifit`.

## Operations

```bash
just anemone-pi-web-stage
just anemone-pi-web-build
just anemone-pi-web-apply
just anemone-pi-web-check
just anemone-pi-web-smoke
```

Staging installs an immutable candidate while the current service remains active and leaves `/var/lib/mimifit-pi-web/agent` untouched. Every stage, apply, finalize and rollback is serialized by `/run/lock/mimifit-pi-web-deploy.lock`. The exact-confirmation production apply creates `/opt/mimifit-pi-web/.update-rollback` exclusively, switches release and non-secret configuration, validates local and public health, preserves PocketBase/Caddy/Telegram PIDs, and restores the previous release on failure. Stage and apply fail closed while recovery evidence remains armed.

After an interrupted operator process, explicitly restore the armed release with:

```bash
just anemone-pi-web-apply rollback MIMIFIT-PI-WEB-PRODUCTION-UPDATE
```

Rollback evidence is deleted only after the restored local and public service pass health checks. A failed rollback retains that evidence for diagnosis.

The live smoke contains no confirmation path and can create only a temporary proposal followed by rejection and replay.

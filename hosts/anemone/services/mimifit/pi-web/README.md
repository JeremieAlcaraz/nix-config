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
just anemone-pi-web-finalize
just anemone-pi-web-check
just anemone-pi-web-smoke
```

Staging installs an immutable stopped candidate and copies the existing Web Pi session state. Finalization briefly stops the promoted canary process, resynchronizes state, starts this final service on the same loopback port, validates the unchanged public route, then deletes superseded canary and OpenAI host artifacts. The destructive finalization requires exact confirmation.

The live smoke contains no confirmation path and can create only a temporary proposal followed by rejection and replay.

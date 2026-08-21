# MimiFit Pi Web canary

Isolated loopback-only Web canary for issue #204. It runs the pinned MimiFit Pi runtime, `.pi/extensions/mimifit` and `@mimifit/assistant-core` without replacing `mimifit-assistant.service`.

## Boundaries

- Service: `mimifit-pi-web-canary.service`
- Bind: `127.0.0.1:8093`
- Runtime: `pi`, provider mode `disabled`
- Immutable release: `/opt/mimifit-pi-web-canary/releases/<source>-node<version>`
- Mutable state: `/var/lib/mimifit-pi-web-canary/agent`
- Config: `/etc/mimifit-pi-web-canary/canary.env`
- Provider credential: systemd `LoadCredential` from the existing root-owned Clover key
- Publication: none; no Tailscale route is created
- Rollback: stop/disable the canary; production stays on `custom-ai-sdk`

The Web canary and Telegram worker have different users, state directories, session stores, locks and process trees. They share only immutable product code and the owner-authorized PocketBase API.

## Commands

Dry-runs:

```bash
just anemone-pi-web-canary-stage
just anemone-pi-web-canary-cutover
```

Build-only validation:

```bash
just anemone-pi-web-canary-build
```

After reviewed commits and separate production approval:

```bash
just anemone-pi-web-canary-stage stage
just anemone-pi-web-canary-cutover apply MIMIFIT-PI-WEB-CANARY
just anemone-pi-web-canary-check
just anemone-pi-web-canary-smoke apply MIMIFIT-PI-WEB-LIVE-SMOKE
```

Rollback:

```bash
just anemone-pi-web-canary-cutover rollback MIMIFIT-PI-WEB-CANARY
```

Stage leaves the service disabled/stopped and proves that PocketBase, the legacy assistant and Telegram retain their prior PID/state. Apply starts and restart-tests only the canary. Neither command publishes port 8093 or assigns production traffic.

## Test manuel Web sans publication

Dans un premier terminal :

```bash
ssh -N -L 18093:127.0.0.1:8093 root@anemone
```

Dans le checkout MimiFit, lancer une UI locale pointant sur PocketBase production et le tunnel canary :

```bash
VITE_POCKETBASE_URL=https://host.tailnet.example \
VITE_MIMIFIT_ASSISTANT_URL=http://127.0.0.1:18093 \
nix develop .#web -c pnpm web:dev -- --host 127.0.0.1
```

Ouvrir `http://127.0.0.1:5173`, se connecter normalement, puis tester texte, contexte, requêtes et une proposition rejetée. Le Web de production continue d'utiliser `custom-ai-sdk` pendant ce test.

## Reviewed lifecycle

The confirmation-gated live smoke uses an authenticated owner request, calls `mimifit_query`, creates a temporary custom-exercise proposal, proves zero canonical write, then rejects and replays rejection in separate Web turns. If the model does not reject, the script safely rejects the proposal through the bounded review endpoint before failing. The script contains no confirmation call; a real confirmation is excluded unless a separate disposable operation and explicit approval are supplied.

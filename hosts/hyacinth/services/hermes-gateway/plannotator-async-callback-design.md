# Plannotator async callback design for hyacinth

## Status

Design for `infra#383`. Implementation is intentionally split into follow-up tasks:

- `infra#384` — add a Hermes callback endpoint for Plannotator feedback.
- `infra#385` — add callback-link generation for Telegram sessions.
- `infra#386` — validate the full async flow from Telegram.

## Current synchronous behavior

The current MVP uses `hermes-plannotator-annotate` synchronously:

```text
Telegram request
  -> Hermes runs hermes-plannotator-annotate <target>
  -> wrapper starts Plannotator on hyacinth:19432
  -> user opens https://host.tailnet.example/
  -> wrapper blocks until Approve / Send Annotations / Close
  -> wrapper prints final JSON on stdout
  -> Hermes continues the Telegram turn
```

This works, but it couples the Hermes turn lifetime to the human review session.
If the user spends 20 minutes annotating a chapter, Hermes is still waiting on the wrapper process.

There is currently no explicit Plannotator session TTL in the wrapper. The session lasts until one of these happens:

- the user approves, sends feedback, exits, or closes the Plannotator session in a way the CLI handles;
- the wrapper/Plannotator process is killed;
- the gateway task/session is cancelled;
- the host/service is restarted.

The remote URL is stable, but the active backing Plannotator process is per invocation.

## Desired async behavior

Async mode should decouple "open a Plannotator session" from "wait for feedback":

```text
Telegram request
  -> Hermes creates a pending Plannotator session record
  -> Hermes starts/opens Plannotator with callback metadata
  -> Hermes immediately replies with the Plannotator link
  -> user annotates at their own pace
  -> Plannotator posts feedback to Hermes callback endpoint
  -> Hermes validates session/token
  -> Hermes sends feedback into the original Telegram conversation
  -> Hermes can continue applying the requested changes
```

The user-facing goal is:

```text
Ask -> get link immediately -> annotate later -> Hermes resumes automatically in Telegram
```

## Non-goals

- Do not expose Plannotator publicly; keep Tailscale-only access.
- Do not allow arbitrary filesystem paths. The existing annotation root restrictions remain in force.
- Do not remove the synchronous wrapper immediately; keep it as a fallback and smoke-test path.
- Do not support unlimited concurrent sessions in the first async implementation unless session isolation is explicit.

## Session state

Store pending session records under Hermes mutable runtime state:

```text
/root/.local/state/hermes-runtime/plannotator-sessions/<session-id>.json
```

A session record should contain:

```json
{
  "id": "pln_...",
  "status": "pending",
  "created_at": "2026-06-30T12:00:00Z",
  "expires_at": "2026-06-30T18:00:00Z",
  "target": "/root/c/workspaces/book-generator/chapter-3.md",
  "target_kind": "file",
  "origin": "telegram",
  "telegram": {
    "platform": "telegram",
    "chat_id": "...",
    "thread_id": "...",
    "user_id": "...",
    "reply_to_message_id": "..."
  },
  "callback": {
    "token_hash": "sha256:...",
    "used_at": null
  },
  "result": null,
  "error": null
}
```

Notes:

- Store only a token hash, not the raw callback token.
- Store enough Telegram routing metadata to send a message back to the same conversation or topic after the original Hermes turn has ended.
- Use atomic writes: write to `*.tmp`, then rename.

## Session IDs and tokens

Session IDs identify records; callback tokens authorize writes.

Recommended format:

```text
session_id = pln_<random_urlsafe_128_bits>
callback_token = pct_<random_urlsafe_256_bits>
```

Callback requests must include both:

```http
POST /api/plannotator/callback
Authorization: Bearer <callback_token>
Content-Type: application/json

{
  "session_id": "pln_...",
  "decision": "annotated",
  "feedback": "...",
  "annotations": [...],
  "approved": true,
  "target": "..."
}
```

Validation:

1. Find the session by `session_id`.
2. Reject if missing, expired, completed, or cancelled.
3. Hash supplied bearer token and compare with stored `token_hash` using constant-time compare.
4. Mark callback as used before or atomically with dispatch to prevent duplicate application.
5. Persist the callback payload for audit/debugging.

## Expiration and cleanup

Recommended initial TTL:

```text
6 hours
```

Rationale: long enough for human reading/review sessions, short enough that stale links do not remain valid indefinitely.

Cleanup can be lazy initially:

- on session creation, scan and mark old pending sessions as expired;
- on callback, reject expired sessions;
- later, add a periodic cleanup if needed.

Expired session handling should send a clear response to Plannotator:

```json
{"ok": false, "error": "session expired"}
```

If possible, also send a Telegram note when a callback arrives after expiration:

```text
J'ai reçu un retour Plannotator pour une session expirée; peux-tu relancer l'annotation ?
```

## Telegram delivery

The callback handler should send a Telegram message through Hermes' existing send-message/platform plumbing, using the stored chat/thread metadata.

A successful callback should produce a concise Telegram message such as:

```text
J'ai reçu tes annotations Plannotator pour book-generator/chapter-3.md.
Je vais les appliquer maintenant.
```

MVP decision: the callback must notify Telegram and persist the feedback, but it must **not** automatically apply file changes or launch a new modifying agent turn without user confirmation.

After receiving feedback, Hermes should ask for confirmation before applying changes:

```text
J’ai reçu tes annotations. Veux-tu que je les applique au projet ?
```

Rationale:

- avoids stale Plannotator sessions unexpectedly changing a repo;
- gives the user a final checkpoint before edits/commits;
- keeps the callback endpoint simple and safe;
- still preserves the feedback so the next confirmed turn can apply it.

A later implementation may support explicit opt-in auto-apply sessions, but that is not part of the async MVP.

## Plannotator link generation

`infra#385` should decide the exact link format. Two likely options:

### Option A: callback parameters in URL hash/query

```text
https://host.tailnet.example/?session_id=pln_...#callback_token=pct_...
```

Pros:

- Simple to reason about.
- Plannotator UI can read callback metadata.

Cons:

- Token may be visible in browser history/screenshots.
- Query strings may appear in logs; hash is better for secrets if the browser can pass it to the app without server logs.

### Option B: server-side session token file

The wrapper starts Plannotator with environment/config pointing at the session record, and the browser URL stays clean:

```text
https://host.tailnet.example/
```

Pros:

- Less token exposure in links.
- Keeps the visible URL stable.

Cons:

- Harder if multiple async sessions share a single port/app instance.

Recommended MVP: keep the stable URL but add server-side callback metadata if Plannotator can be launched per session. If the UI must receive metadata, prefer URL hash over query string.

## Concurrency model

Current MVP has one live remote Plannotator session at a time because it uses fixed port `19432`.

For async MVP, keep one active live Plannotator process at a time unless/until Plannotator supports per-session routing behind the stable URL. The async callback still adds value because Hermes does not need to block the original Telegram turn.

State machine:

```text
created -> pending -> completed
                 \
                  -> expired
                  -> cancelled
```

If another live Plannotator process is already active, Hermes should tell the user:

```text
Une session Plannotator est déjà ouverte. Termine-la ou ferme-la avant d'en lancer une autre.
```

Future multi-session support can add session-specific ports or reverse proxy routing.

## Path security

Async mode must reuse the existing local target restrictions:

Allowed by default:

```text
/root/c/workspaces
/root/.local/state/hermes-runtime/plannotator-inputs
```

Rules:

- HTTP(S) targets are allowed.
- Local targets must exist.
- Local targets must resolve through `realpath` under an allowed root.
- Symlinks that escape allowed roots are refused.
- Callback payloads must not be allowed to override the original target to an arbitrary local path.

## Failure modes

| Failure | Expected behavior |
| --- | --- |
| Callback session missing | Return 404/JSON error; do not dispatch Telegram feedback. |
| Callback token invalid | Return 403/JSON error; log redacted warning. |
| Session expired | Return 410/JSON error; optionally notify Telegram. |
| Duplicate callback | Return idempotent success if payload already recorded, or 409 if conflicting. |
| Telegram delivery fails | Persist callback result and mark `delivery_error`; allow retry. |
| Gateway restarts | Pending session JSON survives under `HERMES_HOME`. |
| Plannotator closes without feedback | Mark session `cancelled` or `dismissed`; notify Telegram only if useful. |

## Implementation map

### `infra#384` — Hermes callback endpoint

Implement:

- endpoint/tool/service route for `POST /api/plannotator/callback`;
- session store read/write helpers;
- token validation;
- Telegram dispatch from stored routing metadata;
- tests for valid, invalid, expired, duplicate callbacks.

### `infra#385` — callback-link generation

Implement:

- session creation from Telegram flow;
- callback token generation;
- wrapper/Plannotator launch with callback metadata;
- immediate Telegram reply containing the Plannotator URL;
- compatibility fallback to the existing synchronous wrapper.

### `infra#386` — end-to-end validation

Validate:

1. Telegram asks to annotate a workspace file.
2. Hermes creates a pending session and replies with the link.
3. User submits feedback in Plannotator.
4. Callback reaches Hermes.
5. Hermes posts the feedback to the original Telegram conversation.
6. Session record is marked completed.

## Open questions for implementation

- Can the current Plannotator CLI/UI accept callback metadata without code changes, or does Plannotator need a small feature first?
- Should callback endpoint live inside Hermes gateway, a small sidecar, or the Plannotator wrapper?
- Should successful callback resume an agent turn automatically, or first post a Telegram message asking for confirmation?
- What is the preferred TTL: 2h, 6h, 24h?

Initial recommendation: 6h TTL, callback endpoint in Hermes gateway, stable URL where possible, and Telegram confirmation before any callback-triggered file edits. The async MVP should deliver and persist feedback first; applying changes is a separate user-confirmed step.

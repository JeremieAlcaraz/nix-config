# Browser Broker capability policy certification — 2026-09-25

Infra issue: #808
Browser Broker commit: `569002d`

## Certified policy

- Browser Broker `0.4.0`, SQLite schema `4`.
- Exact `profile:*` client scopes; authentication alone grants no browser authority.
- Deny-by-default matrix for `simple-read`, `recipe-authoring`, `e2e-clean` and `operator`.
- Transactional and irreversible actions denied for every profile.
- Persistent global human-control state with 30/60/120 minute bounds.
- Long automation cancelled on handoff; short non-renewable reading may finish.
- New leases and commands locked while human control is active.
- Automation generation advanced on human resume and Chrome recovery.
- Obsolete command references rejected as `409 stale_reference`.
- Browser command adapter remains disabled with `501 feature_not_ready` after an allowed policy decision.

## Automated certification

```text
TypeScript typecheck: passed
node:test: 36/36 passed
npm build: passed
npm audit: 0 vulnerabilities
```

The tests cover the complete allow/deny matrix, exact profile scopes, unknown contract rejection, irreversible action refusal, human-control ownership, operator recovery, pause persistence, bounded expiry, global admission lock, safe resume, stale references and every prior lease/runtime regression.

## Live Browallia proofs

A temporary client carrying only `profile:recipe-authoring` proved:

- `operator` acquisition returned `403 profile_forbidden`;
- `purchase` returned `403 policy_denied`;
- a safe `snapshot` reached the disabled adapter boundary and returned `501 feature_not_ready`;
- human-control mutation returned `403 human_control_forbidden`.

The scoped Marigold controller proved:

- one active `recipe-authoring` lease was cancelled on handoff;
- one active `simple-read` lease was allowed to remain briefly;
- new admission returned `423 automation_paused`;
- the pause survived a Broker restart;
- explicit resume advanced generation from 1 to 2;
- the old short-lease command returned `409 stale_reference`;
- no active certification lease, enabled temporary client, active pause or pending cleanup job remained.

## Dashboard evidence

The live private dashboard passed text, console, page-error and network QA. One benign missing icon request was ignored by the QA preset.

```text
/tmp/browallia-policy-dashboard-live.png
sha256: 6445f33472b28f4a84cb85153fe3712e276e38af9a04495423878b6817326909
```

The evidence shows automation resumed, generation `2`, zero automated targets and no active human-control deadline.

## Preserved boundaries

- No browser command, click or navigation was executed by the Broker.
- CDP remains loopback-only.
- KasmVNC, Chrome profile, cookies, ACLs and Funnel were not changed.
- Base, GUI, Broker and publication checks pass; Jonquil remains denied.

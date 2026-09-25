# Browser Broker lease certification — 2026-09-25

Infra issue: #806  
Browser Broker commit: `4a1462f`

## Runtime

- Browser Broker `0.2.0` on Node `22.23.3`.
- SQLite schema version `2`.
- Listener remains `127.0.0.1:7333` only.
- Published API remains `https://host.tailnet.example`.
- Chrome DevTools remains `127.0.0.1:9222` only.

## Concurrency and ownership proofs

- Two authenticated clients acquired distinct targets concurrently.
- A second lease for the same active target received `409 target_conflict`.
- The second client received `404` when heartbeating the first client's lease.
- A lease group held a root target, child target and popup in unit certification.
- Releasing a group detached every target.
- A detached or expired target was acquired by a new lease.

## Lifecycle proofs

- Heartbeat renewed a renewable lease according to its server profile.
- Renewal stopped at the hard maximum.
- `simple-read` accepted liveness heartbeat without extending expiration.
- A real two-minute `simple-read` lease expired without heartbeat.
- The next lease operation marked the dead-client lease expired and detached its target.
- Repeated release returned the original `releasedAt` and release reason.
- Active ownership survived an actual `browser-broker.service` restart.
- No certification lease or enabled temporary certification client remained afterward.

## Automated suite

```text
TypeScript typecheck: passed
node:test: 13/13 passed
npm build: passed
npm audit: 0 vulnerabilities
```

The tests cover positive and negative auth, contract validation, same-target concurrency, distinct-target parallelism, cross-client isolation, grouped targets, heartbeat sequencing, renewal ceiling, non-renewable leases, dead-client expiration, idempotent release, target reuse and SQLite reopen persistence.

## Boundaries unchanged

- Browser command endpoint still returns `501 feature_not_ready`.
- No Chrome, KasmVNC, ACL, Funnel or profile mutation was added.
- Jonquil remains denied at the Broker TailVIP.
- GUI, Broker and CDP listeners remain loopback-only.

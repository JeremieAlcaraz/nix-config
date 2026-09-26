# Browser Broker runtime safety certification — 2026-09-25

Infra issue: #807
Browser Broker commit: `9c87ae7`

## Certified runtime

- Browser Broker `0.3.0`, SQLite schema `3`.
- Reaper interval: 30 seconds.
- Admission budgets: 8 global targets, 3 targets per client, 2 `e2e-clean` contexts.
- Admission memory floor: 1024 MiB Linux `MemAvailable`.
- systemd limits: `MemoryHigh=512M`, `MemoryMax=768M`, `TasksMax=128`.
- CDP probe: loopback `http://127.0.0.1:9222/json/version` only.

## Automated certification

```text
TypeScript typecheck: passed
node:test: 22/22 passed
npm build: passed
npm audit: 0 vulnerabilities
```

The suite covers HTTP `429`/`503`, global/client/context budgets, memory recovery, periodic expiration, oldest-first exactly-once cleanup, cleanup retry, stable-generation Broker restart, changed-generation invalidation and 100 acquire/release stress cycles.

## Live Browallia proofs

- Three temporary clients reached exactly 8 concurrent targets.
- A fourth target for a client was rejected with `429 resource_exhausted`.
- The ninth global target was rejected with `429 resource_exhausted`.
- Two `e2e-clean` contexts were accepted; the third was rejected.
- Capacity was reused after release.
- A temporary high memory floor caused `503 memory_pressure`; restoring the declared floor reopened admission.
- A two-minute lease expired through the periodic reaper with no intervening API request.
- Its cleanup job completed exactly once.
- Broker restart with stable Chrome generation preserved an active lease.
- Controlled `browser-gui.service` restart changed Chrome generation, invalidated the active lease and completed runtime-restarted cleanup.
- No active certification lease, enabled temporary client or pending cleanup job remained.

## Visual and service proof

After controlled Chrome recovery, a 1920×1080 screenshot showed the maximized non-kiosk Chrome window healthy:

```text
/tmp/browallia-runtime-recovery.png
sha256: c4a85ae08a2774f86f5f43d84db0fb5283bd5714d0c3b7ca011ed9791d985b1a
```

Base, GUI, Broker and publication checks passed afterward. Jonquil remains denied by the Broker ACL, Funnel remains absent, and KasmVNC/Broker/CDP remain loopback-only.

## Safety boundary

The runtime supervisor only reads CDP version metadata. T06 does not navigate, click, inspect cookies or expose CDP. Cleanup is logical until T08 supplies the persistent browser adapter. Chrome remains supervised by `browser-gui.service`; the Broker does not initiate automatic restart loops.

# Persistent Browser runtime certification — 2026-09-25

Infra issue: #809
Browser Broker runtime commit: `3d9cba5`

## Certified runtime

- Browser Broker `0.5.0`, SQLite schema `5`.
- Pinned `agent-browser@0.29.1` native Linux binary.
- One MCP stdio process owned by `browser-broker.service` for the service lifetime.
- Scraping sessions attach to `127.0.0.1:9222` with strict tab pinning.
- `e2e-clean` sessions use unique temporary Chrome profiles outside the scraping profile.
- Policy-approved navigation, snapshot, visible reads, screenshot, scroll, wait, click, fill, select and bounded batches are active.
- Screenshot artifacts are owner-qualified, regular-file verified, SHA-256 checksummed and expire after one hour.
- Service cgroup: `MemoryHigh=2G`, `MemoryMax=3G`, `TasksMax=512` for the Broker, native runtime and at most two e2e Chrome processes.

## Automated certification

```text
TypeScript typecheck: passed
node:test: 45/45 passed
npm build: passed
npm audit: 0 vulnerabilities
```

The suite includes real native MCP initialization, single-process reuse, strict CDP launch arguments, temporary e2e profiles, ordered fail-fast batches, recursive redaction, pre-adapter policy refusal, artifact ownership/checksum/symlink rejection/TTL deletion, HTTP execution and all previous lease, budget, human-control and recovery regressions.

## Live Browallia proofs

A temporary loopback-only fixture proved:

- one real `e2e-clean` context executed `navigate → wait → snapshot → declarative click → wait → read → screenshot`;
- the click changed visible state to `Adapter ready marked`;
- the screenshot downloaded through the owner-qualified API and matched its Broker SHA-256;
- synthetic `password=hunter2` and `Bearer abc.def.ghi` fixture text was redacted from the JSON command response;
- `purchase` returned `403 policy_denied` before runtime execution;
- release closed the e2e browser and removed its temporary profile directory;
- a second e2e context reported `clean`, proving no inherited localStorage marker;
- a scraping lease remained pinned to its target across a full Broker/MCP restart;
- exactly one MCP server process belonged to the restarted Broker;
- final state contained zero active leases, pending cleanup jobs, open bindings, active human-control state or e2e profile directories.

## Visual evidence

```text
/tmp/browallia-browser-runtime-live.png
sha256: da89c4f4d8cd741905b9ff858f89148684d4b8fe301aaaea11f2190246c3eb96
```

The 1280×633 screenshot shows the fixture after the real declarative click. It intentionally contains synthetic secret-like page text to prove that browser artifacts preserve requested visual evidence while API/log redaction protects structured output. No real credential is present.

## Preserved boundaries

- CDP remains loopback-only.
- Broker clients cannot submit raw Agent Browser arguments or arbitrary JavaScript.
- Irreversible actions remain denied by T07.
- Existing human tabs are detached rather than closed; only Broker-owned tabs are closed.
- KasmVNC, scraping profile contents, credentials, ACLs and Funnel were not changed.
- Base, GUI, Broker and publication checks pass; Jonquil remains denied.

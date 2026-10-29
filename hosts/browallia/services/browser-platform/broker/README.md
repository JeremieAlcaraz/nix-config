# Browser Broker runtime on Browallia

This module deploys the private `browser-broker` repository as a hardened loopback-only systemd service.

```bash
./apply.sh dry-run
BROWALLIA_CONFIRM=apply-browallia-broker ./apply.sh apply
./check.sh
```

Defaults:

```text
source     ~/code/browser/broker
listener   127.0.0.1:7333
state      /var/lib/browser-broker
service    browser-broker.service
Node       22.23.3 official linux-x64 tarball, SHA-256 pinned
```

The first apply creates a `marigold` contract client without printing its token. The one-time credential remains root-only at:

```text
/etc/browser-broker/clients/marigold.env
```

Credential distribution to a client is a separate guarded operation. Re-applying does not rotate it. T05 activates durable lease coordination while browser commands remain authenticated `501 feature_not_ready` responses. A lease may own a root target and child/pop-up targets, but the runtime still cannot command Chrome until the adapter story lands.

T06 adds an independent 30-second reaper, budgets of 8 global targets / 3 per client / 2 e2e contexts, a 1024 MiB admission floor, durable cleanup jobs and Chrome-generation reconciliation. The systemd unit additionally caps the Broker at 768 MiB and 128 tasks.

T07 requires exact profile scopes, evaluates commands through a deny-by-default matrix, persists global human-control pause/resume state and advances automation generation after a human or Chrome handoff. The dashboard is available at `https://host.tailnet.example/dashboard`; its controls still require the dedicated bearer token and never persist it.

T08 runs one pinned Agent Browser 0.29.1 MCP process for the service lifetime. Scraping leases use strict tab pinning against loopback CDP; e2e-clean uses lease-scoped temporary Chrome profiles. Policy-approved click/wait/snapshot batches and owner-qualified screenshots are active. The service cgroup allows up to 3 GiB and 512 tasks for the native runtime plus two bounded e2e Chrome processes.

See [`LEASES-CERTIFICATION.md`](./LEASES-CERTIFICATION.md) for lease evidence, [`RUNTIME-CERTIFICATION.md`](./RUNTIME-CERTIFICATION.md) for budgets and recovery, [`POLICY-CERTIFICATION.md`](./POLICY-CERTIFICATION.md) for human handoff, and [`BROWSER-RUNTIME-CERTIFICATION.md`](./BROWSER-RUNTIME-CERTIFICATION.md) for real command/context evidence.

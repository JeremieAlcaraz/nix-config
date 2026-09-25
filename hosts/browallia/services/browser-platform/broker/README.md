# Browser Broker runtime on Browallia

This module deploys the private `browser-broker` repository as a hardened loopback-only systemd service.

```bash
./apply.sh dry-run
BROWALLIA_CONFIRM=apply-browallia-broker ./apply.sh apply
./check.sh
```

Defaults:

```text
source     ~/code/browser-broker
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

See [`LEASES-CERTIFICATION.md`](./LEASES-CERTIFICATION.md) for concurrency, expiration, isolation and restart evidence.

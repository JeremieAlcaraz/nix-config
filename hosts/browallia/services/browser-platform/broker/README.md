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

Credential distribution to a client is a separate guarded operation. Re-applying does not rotate it. T04/T09 expose no browser-control capability: reserved control routes return authenticated `501 feature_not_ready` responses.

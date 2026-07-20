# MimiFit

MimiFit is the private PocketBase workload assigned to the dedicated `anemone` LXC host.

## Current state

This repository migration does not deploy the application:

- PocketBase is not installed;
- no personal MimiFit data exists on the host;
- port `8090` is not listening;
- no Tailscale Serve or `svc:*` service is published;
- backup and restore must be implemented before cutover.

## Runtime boundary

The future deployment must use a native PocketBase binary managed by systemd. The Proxmox LXC is the only container boundary. Docker, Podman, containerd and other nested OCI runtimes are forbidden.

Planned persistent data path:

```text
/var/lib/mimifit
```

## Ownership

Host identity, placement, resources and reconstruction live in:

```text
hosts/anemone/inventory.yaml
hosts/anemone/runbook.md
```

Application deployment files belong in this service directory when the dedicated MimiFit deployment issue begins.

## Safety

Do not publish MimiFit or create personal data until:

1. the native systemd deployment is reviewed;
2. backup and restore are implemented and tested;
3. the local PocketBase health check passes;
4. Tailscale publication is approved separately.

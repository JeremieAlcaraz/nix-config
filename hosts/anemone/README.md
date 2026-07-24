# Anemone

Anemone is the dedicated Proxmox LXC host for the private MimiFit PocketBase service.

## Identity

- Hypervisor: `daisy`
- CTID: `132`
- Hostname: `anemone`
- Runtime: Debian 12 LXC
- LAN observed at creation: `192.0.2.10`
- Tailscale: `192.0.2.20` / `host.tailnet.example`
- Workload declaration: `services/mimifit/`

## Current state

CT132 is a ready base host. PocketBase, personal data, backup automation and Tailscale publication are not deployed yet.

The inventory therefore declares `backup.required: false` (#639): there is no state to protect while `/var/lib/mimifit` does not exist. This is a deferral, not an exemption — the MimiFit deployment issue must flip `backup.required` to `true` and prove an encrypted, restore-tested contract before creating any personal data or publishing a service.

MimiFit must use a native PocketBase binary managed by systemd inside the LXC. Docker, Podman, containerd and other nested OCI runtimes are forbidden for this workload.

## Commands

```bash
just anemone-provision        # dry-run
just anemone-provision apply  # explicit runtime mutation; not part of #588
just anemone-apply            # dry-run placeholder until MimiFit deployment exists
just anemone-check            # read-only runtime verification
```

Historical command names remain compatibility aliases:

```bash
just daisy-mimifit-provision
just daisy-mimifit-host-check
```

See [`runbook.md`](./runbook.md) before any apply.

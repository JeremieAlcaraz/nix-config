# Anemone

Anemone is the dedicated Proxmox LXC host for the private MimiFit PocketBase service.

## Identity

- Hypervisor: `daisy`
- CTID: `132`
- Hostname: `anemone`
- Runtime: Debian 13 LXC
- LAN observed at creation: `192.0.2.10`
- Tailscale: `192.0.2.20` / `host.tailnet.example`
- Workload declaration: `services/mimifit/`

## Runtime state

PocketBase `0.39.9` runs natively as `mimifit-pocketbase.service` under the dedicated non-login `mimifit` user.

- Bind: `127.0.0.1:8090` only
- Active release: `/opt/mimifit/current`
- Persistent state: `/var/lib/mimifit/pb_data`
- Tailscale publication: none
- Backup: encrypted Restic repository `rclone:gdrive_capsule:anemone-mimifit`, 7 daily and 4 weekly snapshots
- Real accounts and personal data: none

The #145 authorization migration is applied, while test-only fixture migrations are excluded from deployment. A non-login bootstrap placeholder with a discarded random password suppresses PocketBase's installer token until the real recovery account is created immediately before the approved personal-data cutover.

The inventory declares `backup.required: true` and `backup.configured: false`. Issue #147 must establish encrypted off-host backup and prove restore before real account creation, personal data or Tailscale publication.

MimiFit uses a native PocketBase binary managed by systemd. Docker, Podman, containerd and other nested OCI runtimes are forbidden.

## Commands

```bash
just anemone-provision        # base-host dry-run
just anemone-apply            # PocketBase deployment dry-run
just anemone-apply apply      # explicit runtime mutation
just anemone-check            # read-only host and workload verification
```

Historical compatibility aliases remain available:

```bash
just daisy-mimifit-provision
just daisy-mimifit-host-check
```

See [`runbook.md`](./runbook.md) before an apply or rollback.

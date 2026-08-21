# Anemone

Anemone is the dedicated Proxmox LXC host for the private MimiFit PocketBase, review-first assistant and static web dashboard services.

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
- Tailscale service: `svc:mimifit-pocketbase`
- Backup: encrypted Restic repository `rclone:gdrive_capsule:mimifit`, 7 daily and 4 weekly snapshots

The review-first assistant runs independently as `mimifit-pi-web.service` under the non-login `mimifit-pi-web` user.

- Bind: `127.0.0.1:8093` only
- Active release: `/opt/mimifit-pi-web/current`
- Persistent Pi state: `/var/lib/mimifit-pi-web/agent`
- Tailscale service: `svc:mimifit-assistant`
- Provider credential: systemd `LoadCredential`; no application-owned OpenAI secret

The web dashboard is served as a static Vite production build by the Debian `caddy` package under the dedicated non-login `caddy` user.

- Bind: `127.0.0.1:8092` only
- Active release: `/opt/mimifit-web/current`
- Persistent state: none; static bundle only, built with build-time-only PocketBase/assistant URLs
- Tailscale service: `svc:mimifit-web`

The approved application and recovery identities and canonical MimiFit data live in PocketBase. Test-only fixture migrations remain excluded from production releases. Backup and restore are configured and certified independently from the stateless assistant and static web runtimes.

MimiFit uses a native PocketBase binary managed by systemd. Docker, Podman, containerd and other nested OCI runtimes are forbidden.

## Commands

```bash
just anemone-provision        # base-host dry-run
just anemone-apply                      # PocketBase deployment dry-run
just anemone-pi-web-stage               # immutable Pi Web release dry-run
just anemone-pi-web-finalize            # final service migration dry-run
just anemone-pi-web-check               # assistant-only verification
just anemone-web-apply                  # web dashboard deployment dry-run
just anemone-web-check                  # web-only verification
just anemone-check                      # read-only host and workload verification
```

Historical compatibility aliases remain available:

```bash
just daisy-mimifit-provision
just daisy-mimifit-host-check
```

See [`runbook.md`](./runbook.md) before an apply or rollback.

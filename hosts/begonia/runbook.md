# Runbook — begonia

## Purpose

Operate the MimiCompo remote workspace host without mixing hypervisor, guest, workspace and app runtime declarations.

## Order

1. Provision (explicit approval): single-use persistent-device Tailscale key, then `LXC_TAILSCALE_AUTHKEY_FILE=… just host-provision begonia apply`. Verify with `just host-check begonia` and a real `tailscale ssh root@begonia`.
2. Credentials (infra#876) and Pi base (infra#863), TUIOS pin (`just tuios install begonia`).
3. Workspace: `just workspace plan begonia mimicompo`, review, `apply` with the reviewed fingerprint, `access-check`, `terminal-start`.
4. App runtime (infra#873), data migration and restore proof (infra#874), Tailscale publication (infra#875).

## Commands

```bash
just host-provision begonia
just host-check begonia
just workspace plan begonia mimicompo
```

`onboot` is false: this is a personal development host. Backup stays `configured: false` until a restore is proven. Destruction is intentionally absent and requires a dedicated, explicitly approved operation.

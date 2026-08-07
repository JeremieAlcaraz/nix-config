# Runbook — Wisteria

## Purpose

Operate CT133 on Daisy as the dedicated `iiiobservability` host. Keep Daisy limited to hypervisor and shared deployment helpers.

## Runtime contract

- Proxmox parent: `daisy`
- CTID: `154`
- Workload path in the guest remains unchanged.
- Repository source: `hosts/wisteria/services/iiiobservability/`
- Engine WebSocket: `ws://0.0.0.0:49134` (in-guest); exposed via Tailscale.
- Engine HTTP/console UI: `http://0.0.0.0:3000` (in-guest); exposed via Tailscale.
- Runtime changes require an explicit apply after dry-run review.

## Commands

```bash
just host-apply wisteria
just host-check wisteria
```

## Reconstruction sequence

1. Confirm the old CT is absent or that destructive replacement has explicit approval.
2. Review the read-only plan with `just host-provision wisteria`.
3. When CT `154` is absent, set `LXC_TAILSCALE_AUTHKEY_FILE=/secure/wisteria-tailscale-authkey` and run `just host-provision wisteria apply`. The provider creates an unprivileged Debian 12 CT directly on `daisy` from `debian-12-standard_12.12-1_amd64.tar.zst` with a `16 GB` `local-zfs` rootfs.
4. Provisioning converges `2` core(s), `2048 MB` RAM, `1024 MB` swap, nesting, tun, network, tags, onboot and protection. Unsafe identity, rootfs or unprivileged drift is refused rather than changed in place.
5. Review `just host-apply wisteria`. On a fresh CT, provide only the required local secret files:
   - `WISTERIA_SECRETS_FILE=/secure/wisteria-secrets.env` when `/etc/daisy-apps/wisteria/secrets.env` is absent or intentionally replaced.
6. Run `just host-check wisteria` and confirm the engine responds and the worker `pi` is registered.

## Smoke tests (post-apply)

```bash
# In-guest
ssh host.tailnet.example -- iii --version
ssh host.tailnet.example -- iii worker list
ssh host.tailnet.example -- iii trigger engine::health::check --json '{}'

# From Mac dev (via Tailscale RPC)
iii trigger engine::health::check --host wisteria:49134 --json '{}'
iii worker list --host wisteria:49134
```

## Incidents & on-call

- **Engine unreachable** : `ssh wisteria sudo systemctl status iii` ; restart via `sudo systemctl restart iii`.
- **Worker `pi` not registered** : `iii worker status pi` ; check logs `iii worker logs pi -f`.
- **Auth errors on `pi::run`** : re-check SOPS secrets mount at `/etc/daisy-apps/wisteria/secrets.env` and bind-mount of `auth.json` into the worker VM workspace.
- **OOM kills on worker** : re-tune `iii-worker-config.yaml` RAM (cf. TASK-PIIII-008, target 1 GiB).

## Maintenance windows

None scheduled. Single-user dev host. Apply changes ad-hoc after dry-run review.

## Backup / restore

V1 : pas de backup (cf. TASK-PIIII-014). Traces en mémoire engine, max 1M spans, ~24h rétention.

## References

- EPIC factory : `~/code/infra/_factory/epic-piiii-observability-iii-pi-tracing/`
- Skill infra-create-lxc-host : `~/code/agents/skills/infra-create-lxc-host/SKILL.md`
- Skill gitea-workflow : `~/code/agents/skills/gitea-workflow/SKILL.md`
- iii.dev : https://iii.dev- iii-hq/workers/pi : https://github.com/iii-hq/workers/tree/main/pi
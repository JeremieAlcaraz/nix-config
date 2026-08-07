# Wisteria

`wisteria` is the dedicated Daisy LXC host for the **iii observability stack** — engine + worker `pi` (microVM-in-lxc). Reachable via Tailscale at `host.tailnet.example` and via services `svc:iiiobservability` (engine RPC + console UI).

## Identity

- Hypervisor: `daisy`
- CTID: `154`
- Runtime: Debian 12 LXC (unprivileged, nesting enabled)
- Workload declaration: `services/iiiobservability/`
- Tailscale service: `svc:iiiobservability` → `wisteria:49134` (engine RPC); `wisteria:3000` (console UI)
- Engine WebSocket: `ws://host.tailnet.example:49134`

## What runs here

- `iii` engine (v0.22+) — process communication engine for distributed workers.
- `iii-worker` — microVM runtime (Firecracker-style, 2 vCPU / 1 GiB tuned per TASK-PIIII-008).
- Worker `pi` (from `iii-hq/workers/pi`) — runs Pi coding-agent headless turns, mirrors raw events onto `pi::events`, streams `AgentEvent` frames onto `agent::events`.
- Configuration worker `pi` (via `configuration::set`) — defaults for `cwd`, `model`, `thinking_level`, `tools`, `agent_dir`.

## Safe commands

```bash
just host-provision wisteria       # read-only provisioning plan
just host-provision wisteria check # remote read-only LXC drift check
just host-apply wisteria           # dry-run by default
just host-check wisteria           # read-only remote check
```

The repository promotion does not change CT placement, runtime paths, services, data, Tailscale or Notion. See [`runbook.md`](./runbook.md) for full operational procedures.

## See also

- EPIC factory : `~/code/infra/_factory/epic-piiii-observability-iii-pi-tracing/`
- Service workload : `services/iiiobservability/`
- Runbook : `runbook.md`
- Recap test initial : `~/tries/piiii-observability/README.md`
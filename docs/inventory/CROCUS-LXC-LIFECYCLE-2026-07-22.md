# Crocus production LXC lifecycle hardening — 2026-07-22

Issue: #614

## Boundary

Seven production LXC containers on Crocus were converged from the inherited Proxmox defaults `onboot=0` and `protection=0` to the explicit Git-owned policy `onboot=1` and `protection=1`.

The approved runtime operation changed only those two flags. It did not restart, start, stop, delete, migrate, restore, snapshot, reconfigure networking, mutate Tailscale, touch application data or expose secrets. No Nix command was run.

Aster sandbox, Hyacinth lab, Seedling template and Foxglove missing remained outside the helper's fail-closed allow-list.

## Reviewed policy

| Host | CTID | Environment | onboot | protection | Boot concern |
| --- | ---: | --- | --- | --- | --- |
| Calendula | 110 | production | true | true | Notification endpoints and Tailscale can be temporarily unavailable. |
| Camellia | 114 | production | true | true | Caddy may precede Tailscale, Mimosa or external endpoints. |
| Clover | 115 | production | true | true | Tailscale Serve and provider endpoints may become ready later. |
| Bellflower | 116 | production | true | true | Matrix bridge retries until Larkspur and external providers are ready. |
| Fuchsia | 117 | production | true | true | Matrix Meta bridge retries until Larkspur and Tailscale are ready. |
| Larkspur | 118 | production | true | true | Matrix core is the dependency for bridge CTs; no Proxmox service order is assumed. |
| Carnation | 119 | production | true | true | Instagram bridge retries until Larkspur and external providers are ready. |

The runbooks document these dependency expectations. The change also corrected stale CTID prose in the Fuchsia and Larkspur runbooks; their inventories and runtime identities were already correct.

## Fail-closed workflow

`ops/proxmox/lxc-app-host/lifecycle-flags.py` provides four explicit modes:

```bash
just lxc-lifecycle-flags <host> dry-run
just lxc-lifecycle-flags <host> check
just lxc-lifecycle-flags <host> apply <host>
./ops/proxmox/lxc-app-host/lifecycle-flags.py --host <host> rollback \
  --evidence <before.json> --confirm rollback:<host>
```

Dry-run is offline. Check is remote read-only. Apply requires the exact host confirmation, records config and status evidence before mutation, and verifies afterward that:

- only `onboot` and `protection` differ;
- the CT remains running;
- uptime has not reset;
- the requested flags are present.

Rollback is likewise host- and evidence-bound. The offline test suite proves rollback to the captured flags without altering a live production CT after successful convergence.

## Runtime evidence

Each first apply recorded a before snapshot under `~/.local/state/infra/lxc-lifecycle-flags/`:

| Host | Evidence SHA-256 |
| --- | --- |
| Calendula | `4674ee8d10403011000547c86fd694893bfb9723a214338409f781d3316f3b5a` |
| Camellia | `9e6b59266a0b49537a48c2159c39d68ffa2b3b6be19bebcd3f39d9b720aa65d7` |
| Clover | `251bd4560fd6cbc3d9bfba3d0653e42e3be7b2e90ec436925f28a067faa05974` |
| Bellflower | `6b5ddfa0e920e59aa25687ec91e2890861907cbd8e5dd0f06aa6e7e3e0034242` |
| Fuchsia | `047044f64c813fedea086ff406924478f7d3d03715acdd186887102f8b296970` |
| Larkspur | `d1a37db2cb0495765824a71027c03b6b59bfb6c6cf74f434da52046128d71792` |
| Carnation | `3a91f732d520b982d16c84812cb107ad79884c5bc389d3ff6bcd2013a077a772` |

All seven CTs remained `running`, their uptimes increased across the operation, and the second apply reported `already converged` without issuing another `pct set`.

Post-apply health checks passed for Reminderd, Camellia/Caddy, Clover/CLIProxyAPI, and all Matrix `nerdctl` containers on CTs 116–119. No failed systemd unit was reported on those Matrix hosts.

## Reconciliation result

Before apply, the reviewed Git change deliberately produced 14 lifecycle drift findings: two flags for each of seven CTs.

After apply:

| Category | Count |
| --- | ---: |
| OK | 441 |
| Modeled drift | 0 |
| Observed/unsupported | 31 |
| Allow-listed | 1 |
| Fail | 0 |

The remaining allow-listed item is the pre-existing Snowdrop identity exception tracked by #613. No lifecycle exception remains.

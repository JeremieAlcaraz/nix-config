# Seedling reconstruction certification — 2026-07-25

Issue: #627
Matrix row: `seedling` — `PASS-NO-RESTORE`

## Scope

Seedling is the Crocus LXC template (CTID 106) used as the clone-and-boot base
for Tailscale-ready Debian containers. Like the NixOS QEMU templates, it has
no application data, so this certification proves complete disposable
reconstruction without a restore step. It does not modify the production
template.

Unlike Edelweiss/Verbena, Seedling embeds a reusable Tailscale auto-join key
and always starts `tailscaled.service` at boot. This certification's primary
safety proof is that the clone never obtains a tailnet identity while
disconnected, not merely that the service stays inactive.

## Approval

Confirmed by the user with the exact token `certify:seedling:94e3fa89e855b3de`,
matching commit `9c89ca38b97d715375c97316b6110f4d315e6c63`.

This was the third approved attempt for this row:

1. `certify:seedling:808b51e8951313ce` (commit `85c2cea4`) — failed because the guest check incorrectly required `tailscaled.service` to be inactive, which the template never satisfies.
2. `certify:seedling:85ee848c81ce3dc5` (commit `cf2542de`) — failed because the guest check incorrectly required an empty `tailscaled.state`, which always contains a locally generated `_machinekey` regardless of any join attempt.
3. `certify:seedling:94e3fa89e855b3de` (commit `9c89ca38`) — succeeded after the check was corrected to assert `tailscale status --json` reports `NeedsLogin`/offline/no IPs.

Both earlier failed attempts cleaned up completely on their own; each was independently verified against live Proxmox and Tailscale state and archived via the cleanup gate before this row was approved. See `FLEET-RECONSTRUCTION-CERTIFICATION.md` for the full root-cause history.

## Result

| Phase | Result |
| --- | --- |
| Preflight (source profile check) | PASS |
| Full clone to disposable CTID 9106 | PASS |
| Boot + `pct exec` reachability | PASS |
| Guest identity (`seedling-cert`, present machine-id, interface down, `tailscale status --json` NeedsLogin/offline/no IPs) | PASS |
| Graceful shutdown | PASS |
| Source template immutability | PASS |
| Tailnet comparison (no new device) | PASS |
| Cleanup (CT + volume destroyed, verified absent) | PASS |

Ledger evidence: `~/.local/state/infra/fleet-certification/history/2026-07-25T125737+0000-seedling.json` (local, out of Git; contains no secret material).

## Evidence summary

- Source: Crocus CTID 106, stopped, `template=1`, unchanged before/after.
- Disposable clone: CTID 9106 / `seedling-cert`, full clone on `local-zfs`.
- Network: `link_down=1` explicitly applied by the adapter before boot; clone never joined the tailnet.
- Guest hostname: `seedling-cert`; `/etc/machine-id` present; `eth0` administratively down; `tailscale status --json` reported `BackendState: NeedsLogin`, `Self.Online: false`, no `TailscaleIPs`.
- Post-cleanup live check: CTID 9106 absent from `pvesh get /cluster/resources`; no `subvol-9106-*` volume on `local-zfs`; no Tailscale identity containing `seedling-cert`.

## Classification

`PASS-NO-RESTORE`: full disposable reconstruction proved for a stateless host, matching the sibling Edelweiss and Verbena results. There is no application data to restore for a template, so this is the maximum achievable result for this row. All three template-family members are now certified.

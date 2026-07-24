# Verbena reconstruction certification — 2026-07-24

Issue: #627
Matrix row: `verbena` — `PASS-NO-RESTORE`

## Scope

Verbena is a stateless Crocus QEMU template (VMID 104), paired with Edelweiss
across non-shared node-local storage. Like Edelweiss, it has no application
data, so this certification proves complete disposable reconstruction
without a restore step. It does not modify the production template.

## Approval

Confirmed by the user with the exact token `certify:verbena:1aca37edfc163c92`,
matching commit `7ffc71b78d1e159106e1d0d9a96b87f15059c65f`.

## Result

| Phase | Result |
| --- | --- |
| Preflight (source profile + identity check) | PASS |
| Full clone to disposable VMID 9104 | PASS |
| Boot + QEMU Guest Agent | PASS |
| Guest identity (`nixos-template`, fresh machine-id, no Tailscale state) | PASS |
| Graceful shutdown | PASS |
| Source template immutability | PASS |
| Tailnet comparison (no new device) | PASS |
| Cleanup (VM + volumes destroyed, verified absent) | PASS |

Ledger evidence: `~/.local/state/infra/fleet-certification/history/2026-07-24T195023+0000-verbena.json` (local, out of Git; contains no secret material).

## Evidence summary

- Source: Crocus VMID 104, stopped, `template=1`, unchanged before/after.
- Disposable clone: VMID 9104 / `verbena-cert`, full clone on `local-zfs`.
- Network: inherited `link_down=1`; clone never joined the tailnet.
- Guest hostname: `nixos-template`; `/etc/machine-id` freshly generated; `/var/lib/tailscale/tailscaled.state` absent; `tailscaled.service` inactive.
- Post-cleanup live check: VMID 9104 absent from `pvesh get /cluster/resources`; no `vm-9104-*` volume on `local-zfs`; no Tailscale identity containing `verbena-cert` or `nixos-template`.

## Classification

`PASS-NO-RESTORE`: full disposable reconstruction proved for a stateless host, matching the sibling Edelweiss result. There is no application data to restore for a template, so this is the maximum achievable result for this row.

Both node-local NixOS templates (Edelweiss/Muscari and Verbena/Crocus) are now certified.

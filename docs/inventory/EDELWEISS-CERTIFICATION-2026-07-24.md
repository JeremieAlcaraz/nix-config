# Edelweiss reconstruction certification — 2026-07-24

Issue: #627
Matrix row: `edelweiss` — `PASS-NO-RESTORE`

## Scope

Edelweiss is a stateless Muscari QEMU template (VMID 101) with no application
data, so this certification proves complete disposable reconstruction
without a restore step. It does not modify the production template.

## Approval

Confirmed by the user with the exact token `certify:edelweiss:a9edb703825c6d34`,
matching commit `d0b99ce020ffc231ef8381c517701f134a852ff1`.

## Result

| Phase | Result |
| --- | --- |
| Preflight (source profile + identity check) | PASS |
| Full clone to disposable VMID 9101 | PASS |
| Boot + QEMU Guest Agent | PASS |
| Guest identity (`nixos-template`, fresh machine-id, no Tailscale state) | PASS |
| Graceful shutdown | PASS |
| Source template immutability | PASS |
| Tailnet comparison (no new device) | PASS |
| Cleanup (VM + volumes destroyed, verified absent) | PASS |

Ledger evidence: `~/.local/state/infra/fleet-certification/history/2026-07-24T145932+0000-edelweiss.json` (local, out of Git; contains no secret material).

## Evidence summary

- Source: Muscari VMID 101, stopped, `template=1`, unchanged before/after (byte-identical config diff).
- Disposable clone: VMID 9101 / `edelweiss-cert`, full clone on `local-zfs`.
- Network: inherited `link_down=1`; clone never joined the tailnet.
- Guest hostname: `nixos-template`; `/etc/machine-id` freshly generated; `/var/lib/tailscale/tailscaled.state` absent; `tailscaled.service` inactive.
- Post-cleanup live check: VMID 9101 absent from `pvesh get /cluster/resources`; no `vm-9101-*` volume on `local-zfs`; no Tailscale identity containing `edelweiss-cert` or `nixos-template`.

## Classification

`PASS-NO-RESTORE`: full disposable reconstruction proved for a stateless host. There is no application data to restore for a template, so this is the maximum achievable result for this row.

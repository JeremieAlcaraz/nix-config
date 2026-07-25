# Full-fleet reconstruction certification

Issue: #627

## Purpose

This program certifies the operational reconstruction promise of every first-class host without replacing or restoring over production. It is strictly serial: one host owns the active resource ledger, and the next host cannot start until cleanup is proven empty.

The versioned starting matrix is `docs/inventory/fleet-reconstruction-matrix.json`, generated from the 41 v1 inventories.

## Current matrix

| Classification | Count |
| --- | ---: |
| Template clone | 3 |
| LXC reconstruction | 23 |
| QEMU reconstruction | 6 |
| Read-only boundary | 6 |
| Negative contract | 3 |
| **Total** | **41** |

Current results (2026-07-25):

| Result | Count |
| --- | ---: |
| PENDING | 35 |
| PASS-NO-RESTORE | 3 |
| N/A | 3 |

`#615` (stateful Crocus backup/restore contracts) is closed; every previously `BLOCKED` row (Calendula, Clover, Bellflower, Fuchsia, Larkspur, Carnation, Primrose) now carries a certified restic backup and is back to `PENDING`. Anemone correctly reverted to no backup requirement since its MimiFit workload does not exist yet.

**All three template-family members are certified `PASS-NO-RESTORE`**: Edelweiss (see [`EDELWEISS-CERTIFICATION-2026-07-24.md`](EDELWEISS-CERTIFICATION-2026-07-24.md)), Verbena (see [`VERBENA-CERTIFICATION-2026-07-24.md`](VERBENA-CERTIFICATION-2026-07-24.md)) and Seedling (see [`SEEDLING-CERTIFICATION-2026-07-25.md`](SEEDLING-CERTIFICATION-2026-07-25.md)). The template family is complete; the deterministic next pilot recommendation moves on to the first disposable LXC application host, **Anemone**.

## Commands

```bash
just fleet-certification-plan
just fleet-certification-plan edelweiss
just fleet-certification-matrix-generate
just fleet-certification-matrix-check
just fleet-certification-run edelweiss dry-run
just fleet-certification-run edelweiss apply 'certify:edelweiss:<plan-hash>'
just fleet-certification-cleanup-check edelweiss <observed.json>
just fleet-certification-test
```

There is intentionally no all-host or parallel apply command.

## Phase 1 harness

The offline harness consists of:

- `scripts/inventory/fleet-certification-policy.json` — ordering, forbidden operations, blockers and cleanup categories;
- `scripts/inventory/plan-fleet-certification.py` — deterministic 41-host matrix and exact per-host confirmation;
- `scripts/inventory/run-host-certification.sh` — serial runner that refuses missing adapters before opening a ledger;
- `scripts/inventory/verify-test-cleanup.py` — stable-ID cleanup gate and ledger archival;
- `tests/inventory/test-fleet-certification-harness.py` — matrix, serialisation, cleanup and Tailscale ownership fixtures.

State is written outside Git under `${XDG_STATE_HOME:-~/.local/state}/infra/fleet-certification/` with mode 0600 ledgers. An open ledger blocks a different host. Adapters are reviewed per host and live apply is refused until an executable adapter exists. The Edelweiss adapter additionally refuses source/template drift, a running source, any existing VMID 9101 object or volume, and any plan that differs from Muscari VMID 101 → disposable VMID 9101. The Verbena adapter mirrors the same contract for Crocus VMID 104 → disposable VMID 9104. The Seedling adapter mirrors the same contract for the Crocus LXC template CTID 106 → disposable CTID 9106, using `pct` instead of `qm`.

## Cleanup ownership

Each adapter must append only test-owned resources to the active ledger:

- Proxmox objects;
- volumes and snapshots;
- Tailscale devices by stable device ID;
- ephemeral auth keys and routes;
- restore paths, databases and buckets;
- temporary users and secret files;
- local artifacts.

Cleanup comparison uses stable IDs. A pre-existing device named `edelweiss-1` is preserved when the ledger owns a different device ID; renaming cannot trick the checker into deleting an unrelated node.

If an adapter exits unsuccessfully, the ledger becomes `CLEANUP-BLOCKED` and remains active. No subsequent host may run until cleanup is independently collected, verified and archived.

## Resolved blockers

#615 closed all six stateful Crocus backup/restore blockers with certified restic contracts (declared config + restore evidence per host): Calendula, Clover, Bellflower, Fuchsia, Larkspur, Carnation. Primrose (`cal-worker`) was certified the same way. Anemone correctly reverted `backup.required` to `false` because its MimiFit workload does not exist yet; the obligation returns at cutover. The matrix now has zero `BLOCKED` rows.

Foxglove, Poppy and Whitelily are `N/A` negative-contract rows because they are retired. Foxglove's final absence and deprovisioning evidence is recorded in `hosts/foxglove/RETIREMENT.md`; its former `missing` state was resolved by the explicit retirement decision on 2026-07-22.

## Live baseline observation

The read-only preflight on 2026-07-22 reported one fleet drift unrelated to harness implementation:

```text
gardenia lxc.expected_state expected=stopped actual=running
```

The harness does not stop Gardenia implicitly. This observation must be resolved or explicitly reviewed before Gardenia's row and before final epic reconciliation.

## Safety boundaries

- Each live row requires its current exact confirmation token.
- Production VMID/CTID, disks, databases, buckets and service units are never restore targets.
- Restores use isolated namespaces only.
- Secrets use ephemeral 0600 transport and never enter evidence.
- Nix commands on Marigold are forbidden; NixOS work follows the Magnolia cache-first rule.
- Direct Tailscale reset/re-auth/clear operations on Poppy are forbidden.
- Notion page creation and unbounded Tailscale publication are outside certification adapters.
- Every adapter must clean before returning success.

## Edelweiss pilot contract

`scripts/inventory/certification-adapters/edelweiss.sh` performs one full-clone test while preserving the source template:

1. run the template profile and generalized guest-image checks;
2. prove Edelweiss VMID 101 is a stopped template;
3. prove VMID 9101 and every `vm-9101-*` volume are absent;
4. record source configuration and Tailnet baselines;
5. full-clone to `edelweiss-cert` on Muscari `local-zfs`;
6. prove the inherited NIC remains `link_down=1`;
7. boot and verify QEMU Agent, neutral `nixos-template` hostname, fresh machine ID, absent Tailscale state and inactive Tailscale service;
8. gracefully stop, verify source configuration is unchanged, and compare Tailnet baselines;
9. destroy the clone and all disposable volumes;
10. let the generic cleanup gate independently prove that VMID 9101 and its volumes are absent.

Fixture tests prove success, collision refusal without deleting the pre-existing object, guest-check failure cleanup, and the blocking evidence ledger.

## Verbena pilot contract

`scripts/inventory/certification-adapters/verbena.sh` mirrors the Edelweiss adapter for Crocus VMID 104:

1. run the template profile and generalized guest-image checks;
2. prove Verbena VMID 104 is a stopped template;
3. prove VMID 9104 and every `vm-9104-*` volume are absent;
4. record source configuration and Tailnet baselines;
5. full-clone to `verbena-cert` on Crocus `local-zfs`;
6. prove the inherited NIC remains `link_down=1`;
7. boot and verify QEMU Agent, neutral `nixos-template` hostname, fresh machine ID, absent Tailscale state and inactive Tailscale service;
8. gracefully stop, verify source configuration is unchanged, and compare Tailnet baselines;
9. destroy the clone and all disposable volumes;
10. let the generic cleanup gate independently prove that VMID 9104 and its volumes are absent.

Fixture tests prove the same success/collision/failure-cleanup contract as Edelweiss.

## Seedling pilot contract

`scripts/inventory/certification-adapters/seedling.sh` adapts the same contract for the Crocus LXC template CTID 106, the only remaining untested member of the template family:

1. verify the live source profile directly (stopped, `template=1`, `unprivileged=1`, `nesting=1`, `local-zfs` rootfs, `template` tag) since Seedling has no dedicated pair checker like the NixOS QEMU templates;
2. prove CTID 9106 and every `subvol-9106-*` volume are absent;
3. record source configuration and Tailnet baselines;
4. full-clone to `seedling-cert` on Crocus `local-zfs`;
5. **unlike Edelweiss/Verbena, Seedling's baked-in `net0` has no `link_down` guard**, so the adapter explicitly appends `link_down=1` immediately after cloning and before ever starting the clone — this is required because the template embeds a reusable Tailscale auto-join key, and the guard is the only thing preventing that key from reaching the tailnet during this test;
6. start the clone and confirm it is reachable through `pct exec` (LXC has no QEMU Guest Agent to ping);
7. verify neutral hostname `seedling-cert`, a present `/etc/machine-id`, the network interface administratively down, and `tailscale status --json` reporting `BackendState: NeedsLogin` with `Self.Online: false` and no assigned `TailscaleIPs` — not that `tailscaled.service` is inactive or that `tailscaled.state` is empty, since Seedling's template always starts that service at boot and `tailscaled.state` always contains at least a locally generated `_machinekey` from first start regardless of any join attempt;
8. gracefully stop, verify source configuration is unchanged, and compare Tailnet baselines;
9. destroy the clone and all disposable volumes;
10. let the generic cleanup gate independently prove that CTID 9106 and its volumes are absent.

Fixture tests prove the same success/collision/failure-cleanup contract as Edelweiss and Verbena, including that the `link_down=1` guard is actually persisted on the clone before boot.

### First live attempt and correction — 2026-07-25

The first approved live row (`certify:seedling:808b51e8951313ce`, commit `85c2cea4`) failed at the guest-identity check, not before it: `preflight` and `clone` passed, the clone booted, but the check required `tailscaled.service` to be inactive. Seedling's template always starts that service at boot regardless of connectivity, so the row failed safely without ever proving an actual leak. The adapter's own cleanup trap still ran and fully removed CTID 9106 and its volume; live read-only verification after the failure confirmed no CT, no `subvol-9106-*` volume and no new Tailscale identity remained. The ledger correctly stayed `CLEANUP-BLOCKED` pending review because the row itself did not succeed, even though nothing unsafe was left behind.

The check was first corrected to assert an empty/absent `tailscaled.state` and the interface administratively down, rather than the service's running state.

### Second live attempt and correction — 2026-07-25

The corrected adapter was re-approved (`certify:seedling:85ee848c81ce3dc5`, commit `cf2542de`) and failed again, this time before writing any guest-check evidence. A manual, isolated disposable clone (CTID 9198, outside the reserved adapter CTID range, destroyed immediately after) reproduced the real boot and inspected each condition directly:

- `hostname`, `/etc/machine-id` and `ip link show eth0` (`state DOWN`) all matched expectations;
- `tailscaled.service` was `active`, as already known;
- `/var/lib/tailscale/tailscaled.state` was **never empty** — it always contains at least `{"_machinekey": "..."}`, a locally generated key written the moment `tailscaled` first starts, independent of any join attempt; the `test ! -s` assertion was therefore guaranteed to fail on every real boot;
- `tailscaled.log2.txt` showed `login-interactive` was attempted and then failed repeatedly with `network is unreachable`, confirming `link_down=1` correctly blocked every join attempt;
- `tailscale status --json` reported `BackendState: "NeedsLogin"`, `Self.Online: false`, `TailscaleIPs: null` and a zeroed `PublicKey` — the reliable, authoritative signal that no identity was ever obtained.

The adapter now asserts the interface-down and `tailscale status --json` conditions instead of inspecting `tailscaled.state`. The Tailscale API before/after diff remains the final authoritative proof that no device was registered on the tailnet. Fixture coverage exercises the real boot response (`NeedsLogin`/offline/no IPs) as the expected pass, and a connected/online response with an assigned IP as the expected fail.

Both failed attempts cleaned up completely on their own; each ledger was independently verified against live Proxmox and Tailscale state before being marked `CLEAN` and archived.

## Template family results

Edelweiss completed its full live row on 2026-07-24 under exact confirmation `certify:edelweiss:a9edb703825c6d34` (commit `d0b99ce0`). Verbena completed its full live row the same day under exact confirmation `certify:verbena:1aca37edfc163c92` (commit `7ffc71b7`). Seedling completed its full live row on 2026-07-25 under exact confirmation `certify:seedling:94e3fa89e855b3de` (commit `9c89ca38`), after two earlier approved attempts failed safely on incorrect Tailscale-state checks and were fully cleaned and independently verified before the row was retried. All phases passed for all three, each disposable clone/CT and its volumes were destroyed and independently verified absent, and no Tailscale identity was created for any of them. Full evidence: [`EDELWEISS-CERTIFICATION-2026-07-24.md`](EDELWEISS-CERTIFICATION-2026-07-24.md), [`VERBENA-CERTIFICATION-2026-07-24.md`](VERBENA-CERTIFICATION-2026-07-24.md) and [`SEEDLING-CERTIFICATION-2026-07-25.md`](SEEDLING-CERTIFICATION-2026-07-25.md).

The template family (Edelweiss, Verbena, Seedling) is now fully certified `PASS-NO-RESTORE`.

## Next step

With the entire template family certified, the deterministic recommendation moves to the first disposable LXC application host, **Anemone**. Physical/node/external read-only rows and the now-unblocked stateful Crocus LXC rows remain queued after the low-risk disposable LXC/QEMU application hosts.

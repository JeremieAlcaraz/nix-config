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

Current results (2026-07-24):

| Result | Count |
| --- | ---: |
| PENDING | 36 |
| PASS-NO-RESTORE | 2 |
| N/A | 3 |

`#615` (stateful Crocus backup/restore contracts) is closed; every previously `BLOCKED` row (Calendula, Clover, Bellflower, Fuchsia, Larkspur, Carnation, Primrose) now carries a certified restic backup and is back to `PENDING`. Anemone correctly reverted to no backup requirement since its MimiFit workload does not exist yet.

**Both node-local NixOS templates are certified `PASS-NO-RESTORE`**: Edelweiss (see [`EDELWEISS-CERTIFICATION-2026-07-24.md`](EDELWEISS-CERTIFICATION-2026-07-24.md)) and Verbena (see [`VERBENA-CERTIFICATION-2026-07-24.md`](VERBENA-CERTIFICATION-2026-07-24.md)). The deterministic next pilot recommendation is **Seedling**, the Crocus-local LXC template.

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
7. verify neutral hostname `seedling-cert`, a present `/etc/machine-id`, an empty/absent `tailscaled.state` and the network interface administratively down — not that `tailscaled.service` itself is inactive, since Seedling's template always starts it at boot and `link_down=1` alone already prevents any join attempt from succeeding;
8. gracefully stop, verify source configuration is unchanged, and compare Tailnet baselines;
9. destroy the clone and all disposable volumes;
10. let the generic cleanup gate independently prove that CTID 9106 and its volumes are absent.

Fixture tests prove the same success/collision/failure-cleanup contract as Edelweiss and Verbena, including that the `link_down=1` guard is actually persisted on the clone before boot.

### First live attempt and correction — 2026-07-25

The first approved live row (`certify:seedling:808b51e8951313ce`, commit `85c2cea4`) failed at the guest-identity check, not before it: `preflight` and `clone` passed, the clone booted, but the check required `tailscaled.service` to be inactive. Seedling's template always starts that service at boot regardless of connectivity, so the row failed safely without ever proving an actual leak. The adapter's own cleanup trap still ran and fully removed CTID 9106 and its volume; live read-only verification after the failure confirmed no CT, no `subvol-9106-*` volume and no new Tailscale identity remained. The ledger correctly stayed `CLEANUP-BLOCKED` pending review because the row itself did not succeed, even though nothing unsafe was left behind.

The check was corrected to assert what is actually safety-relevant: an empty/absent `tailscaled.state` (no join was ever persisted) and the interface administratively down (`link_down=1` verified from inside the guest, not just in the Proxmox config), rather than the service's running state. The Tailscale API before/after diff remains the authoritative proof that no device was registered. Fixture coverage now includes the real boot behavior (`tailscaled.service` active but disconnected) as an expected-pass case, and keeps a genuine leak (non-empty `tailscaled.state`) as the expected-fail case.

## Template family results

Edelweiss completed its full live row on 2026-07-24 under exact confirmation `certify:edelweiss:a9edb703825c6d34` (commit `d0b99ce0`). Verbena completed its full live row the same day under exact confirmation `certify:verbena:1aca37edfc163c92` (commit `7ffc71b7`). All phases passed for both, each disposable clone and its volumes were destroyed and independently verified absent, and no Tailscale identity was created for either. Full evidence: [`EDELWEISS-CERTIFICATION-2026-07-24.md`](EDELWEISS-CERTIFICATION-2026-07-24.md) and [`VERBENA-CERTIFICATION-2026-07-24.md`](VERBENA-CERTIFICATION-2026-07-24.md).

## Next step

With both node-local NixOS templates certified, the deterministic recommendation moves to **Seedling**, the Crocus-local LXC template. Physical/node/external read-only rows and the now-unblocked stateful Crocus LXC rows remain queued after the template family.

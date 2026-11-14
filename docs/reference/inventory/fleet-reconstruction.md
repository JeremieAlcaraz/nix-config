# Certification de reconstruction de la flotte

Issue: #627

## Purpose

This program certifies the operational reconstruction promise of every first-class host without replacing or restoring over production. It is strictly serial: one host owns the active resource ledger, and the next host cannot start until cleanup is proven empty.

The versioned starting matrix is `docs/reference/inventory/fleet-reconstruction-matrix.json`, generated from the 41 v1 inventories.

## Current matrix

| Classification | Count |
| --- | ---: |
| Template clone | 3 |
| LXC reconstruction | 23 |
| QEMU reconstruction | 6 |
| Read-only boundary | 6 |
| Negative contract | 3 |
| **Total** | **41** |

Current results (2026-07-26):

| Result | Count |
| --- | ---: |
| PENDING | 30 |
| PASS | 3 |
| PASS-NO-RESTORE | 5 |
| N/A | 3 |

`#615` (stateful Crocus backup/restore contracts) is closed; every previously `BLOCKED` row (Calendula, Clover, Bellflower, Fuchsia, Larkspur, Carnation, Primrose) now carries a certified restic backup and is back to `PENDING`. Anemone correctly reverted to no backup requirement since its MimiFit workload does not exist yet.

**All three template-family members are certified `PASS-NO-RESTORE`**: Edelweiss (see [`EDELWEISS-CERTIFICATION-2026-07-24.md`](../../history/certifications/2026-07-24-edelweiss.md)), Verbena (see [`VERBENA-CERTIFICATION-2026-07-24.md`](../../history/certifications/2026-07-24-verbena.md)) and Seedling (see [`SEEDLING-CERTIFICATION-2026-07-25.md`](../../history/certifications/2026-07-25-seedling.md)). Two stateless LXC application hosts are also certified `PASS-NO-RESTORE`: Anemone (see [`ANEMONE-CERTIFICATION-2026-07-25.md`](../../history/certifications/2026-07-25-anemone.md)) and Aster (see [`ASTER-CERTIFICATION-2026-07-25.md`](../../history/certifications/2026-07-25-aster.md)). Azalea, Bellflower and Calendula are certified `PASS` with real isolated Restic restores (see [`AZALEA-CERTIFICATION-2026-07-26.md`](../../history/certifications/2026-07-26-azalea.md), [`BELLFLOWER-CERTIFICATION-2026-07-26.md`](../../history/certifications/2026-07-26-bellflower.md) and [`CALENDULA-CERTIFICATION-2026-07-26.md`](../../history/certifications/2026-07-26-calendula.md)). Bellflower proves a multi-container Matrix runtime without starting restored sessions; Calendula proves reminder persistence without executing restored reminders. The deterministic next pilot is **Camellia**.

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

Edelweiss completed its full live row on 2026-07-24 under exact confirmation `certify:edelweiss:a9edb703825c6d34` (commit `d0b99ce0`). Verbena completed its full live row the same day under exact confirmation `certify:verbena:1aca37edfc163c92` (commit `7ffc71b7`). Seedling completed its full live row on 2026-07-25 under exact confirmation `certify:seedling:94e3fa89e855b3de` (commit `9c89ca38`), after two earlier approved attempts failed safely on incorrect Tailscale-state checks and were fully cleaned and independently verified before the row was retried. All phases passed for all three, each disposable clone/CT and its volumes were destroyed and independently verified absent, and no Tailscale identity was created for any of them. Full evidence: [`EDELWEISS-CERTIFICATION-2026-07-24.md`](../../history/certifications/2026-07-24-edelweiss.md), [`VERBENA-CERTIFICATION-2026-07-24.md`](../../history/certifications/2026-07-24-verbena.md) and [`SEEDLING-CERTIFICATION-2026-07-25.md`](../../history/certifications/2026-07-25-seedling.md).

The template family (Edelweiss, Verbena, Seedling) is now fully certified `PASS-NO-RESTORE`.

## Anemone pilot contract

Anemone is the first host to test the real reconstruction path documented in `hosts/anemone/scripts/provision.sh`: a full clone from the Seedling LXC template, migrated with restart from Crocus to its declared hypervisor Daisy, allowed to genuinely auto-join the tailnet through the template's embedded Tailscale key. Unlike the template family, this row does not use `link_down`; the real join is the behavior being certified, and cleanup must therefore delete both the disposable CT and the Tailscale device it creates.

`scripts/inventory/certification-adapters/anemone.sh`:

1. verify the live Seedling source profile on Crocus (stopped, `template=1`, `unprivileged=1`, `nesting=1`, `local-zfs` rootfs, `template` tag);
2. prove disposable CTID 9132 and every `subvol-9132-*` volume are absent on both Crocus and Daisy, and that no Tailscale device already uses hostname `anemone-cert`;
3. record production Anemone (CTID 132 on Daisy)'s configuration and status as an immutability baseline; the adapter only ever reads it;
4. full-clone Seedling to `anemone-cert` on Crocus `local-zfs`;
5. `pct migrate --restart 1` the clone from Crocus to Daisy, matching Anemone's declared placement, then explicitly `pct start` it on Daisy; `--restart` does not start an initially-stopped clone, so this separate start is required and mirrors `hosts/anemone/scripts/provision.sh`;
6. wait for the explicitly-started clone to become reachable through `pct exec` on Daisy, then wait for it to obtain a real Tailscale IP;
7. verify `tailscale status --json` inside the guest reports `BackendState: Running`, `Self.Online: true` and at least one assigned `TailscaleIPs` — the genuine join this row is proving;
8. resolve the joined device's stable ID through `scripts/tailscale/ts-device-find.py --hostname anemone-cert` (fails closed on zero or multiple matches) and record it as an owned resource before any cleanup can run;
9. gracefully stop the clone, then verify production Anemone's configuration and status are byte-identical to the preflight baseline;
10. destroy the disposable CT/volumes and delete the owned Tailscale device through `scripts/tailscale/ts-device-delete.py --apply`, which independently re-verifies the device's hostname before deleting anything;
11. let the generic cleanup gate independently prove CTID 9132, its volumes and the Tailscale device are all absent.

Two new reusable, offline-tested Tailscale helpers were added for this row and are available to later application-host rows:

- `scripts/tailscale/ts-device-find.py --hostname <name> [--allow-zero]` — read-only; fails closed on zero (unless `--allow-zero`) or multiple matches so no caller ever guesses which device to act on;
- `scripts/tailscale/ts-device-delete.py --device-id <id> --expect-hostname <name> [--apply]` — deletes by stable device ID only, and independently re-fetches and re-checks the device's current hostname before deleting; a hostname mismatch refuses deletion even with `--apply`.

Both default to dry-run and require OAuth credentials decrypted from `secrets/common.yaml`, matching the existing `ts-service-ensure.py`/`ts-policy-sync.py` pattern. Fixture coverage (`tests/inventory/test-ts-device-find.py`, `tests/inventory/test-ts-device-delete.py`) proves malformed-ID rejection, hostname-mismatch refusal, ambiguous-match refusal and that only the exact requested stable ID is ever deleted.

### Jq pipeline defect found and fixed during offline testing — 2026-07-25

While building the adapter's fixture suite, `capture_observed` intermittently wrote an **empty** `observed.json` even though every input file was valid. The cause was a `jq` pipeline of the form `($x | select(length > 0) | ...) as $ts | {...}`: when `select` filters out its input, it produces zero values, and `as` binds zero times, which means jq emits **nothing at all** for the entire program — not just a null `$ts`, but no output whatsoever. This never happened in the template-family adapters because they never route a possibly-empty document through a `select`-based `as` binding. The fix replaces `select(length > 0)` with an explicit `if length > 0 then ... else null end`, which always produces exactly one value. A defensive `[[ -s "$temporary" ]]` check was also added before every `mv` into `$CERTIFICATION_OBSERVED` so an empty observed-state document can never again silently reach the cleanup gate. This was caught entirely by the offline fixture suite before any live approval; no live Anemone row was affected.

## Anemone result

Anemone completed its live row on 2026-07-25 under exact confirmation `certify:anemone:c83c22355043a81b` (commit `ed0f4cc1`). All phases passed, including the explicit post-migration start, genuine Tailscale join, stable device-ID capture, graceful shutdown, production immutability, CT/volume destruction and deletion of only the owned Tailscale device. The ledger was independently archived `CLEAN`; full evidence is in [`ANEMONE-CERTIFICATION-2026-07-25.md`](../../history/certifications/2026-07-25-anemone.md).

A first approved attempt under `certify:anemone:6a7c3c4d073bcf36` failed safely after migration because `pct migrate --restart 1` does not start an initially-stopped clone. Its cleanup completed and was independently archived `CLEAN` before the adapter was corrected, committed, tested and re-authorized.

## Aster pilot contract

Aster is not just a base LXC identity test. Its useful state is a Pi worker assembled after cloning Seedling: packages, a locally built Pi release, the curated `agents` runtime, auth layout and the `/srv/pi-worker/runs` workspace contract. The certification adapter therefore reproduces that complete declared worker baseline on a disposable linked clone without copying any production secret.

`scripts/inventory/certification-adapters/aster.sh`:

1. binds the plan to the exact clean Pi source commit and exact tracked `agents` source commit;
2. archives the tracked `agents` commit rather than reading the dirty worktree, so unrelated/unreviewed local files can never enter the test guest;
3. validates stopped Seedling template CT106 and proves CTID 9112, its linked-clone volume and hostname `aster-cert` are absent; the linked clone deliberately omits `--storage`, because Proxmox inherits the template storage and rejects that option for linked clones;
4. records production Aster CT112's config and status as an immutable baseline;
5. linked-clones Seedling to CT9112 on Crocus and explicitly starts it;
6. proves the guest hostname and a genuine online Tailscale join, then records the new device's stable ID;
7. runs Aster's package bootstrap and local Pi release installer against CT9112 through their CTID/host overrides;
8. synchronizes the archived runtime using a generated `0600` synthetic `{}` auth file and empty OAuth directory — never production auth, API keys or worker environment values;
9. proves inside the guest with the required Python baseline (not an undeclared `jq` dependency) that only the synthetic auth exists, creates the empty ephemeral runs root, and runs the full canonical `hosts/aster/scripts/check.sh` health contract;
10. verifies production CT112 remained byte-identical and continuously running;
11. shuts down and destroys CT9112, removes local build/archive/auth artifacts and Crocus staging, and deletes only the recorded Tailscale device;
12. lets the generic cleanup gate independently prove all owned resources absent.

Offline fixtures cover linked-clone success (including refusal of the invalid `--storage` option), exact source pinning, exclusion of an untracked secret sentinel, CTID collision refusal, interrupted bootstrap cleanup and an intentionally failed Tailscale deletion that leaves the ledger visibly `CLEANUP-BLOCKED`. They also require the Pi installer to use a detached Git worktree and `npm pack --ignore-scripts`, and forbid `npm run release:local`: that command independently runs checks/tests and regenerates model catalogs from live APIs, which is unsuitable for a commit-pinned reconstruction.

### Production check drift found during preparation

The canonical Aster check initially failed on an empty `harness/pi/sessions/--root--` directory created by an older Pi invocation. The safety intent is to reject Pi harness session **data**, not harmless empty directories or legitimate SDK source trees such as `@anthropic-ai/sdk/resources/beta/sessions`. The check and runtime-sync verifier now scope the rule exactly to `harness/pi/sessions/`, rejecting non-directory entries there while tolerating empty directory scaffolding. The Pi model-list smoke also uses the documented `--no-session` option so it cannot create session data. In addition, every remote `pct exec` check is bounded by `timeout --kill-after`, and the Neovim version check no longer pipes into `head`; a historical `nvim --version | head -1` attachment was found still suspended on Crocus. A second contradiction was fixed: staged source still rejects copied `node_modules`, while the post-deploy guest check now permits dependency directories intentionally generated by the sync script's own `npm ci`/`npm install` phase. No production process was killed or mutated during adapter preparation, and the corrected read-only Aster check passes.

### Live attempts and corrections — 2026-07-25

Seven approved live attempts were required before Aster passed, each failing safely with a fully cleaned and independently archived `CLEAN` ledger before the next correction:

1. `certify:aster:87ce29e0b3a32562` (commit `3e4eb933`) failed before any CT was created: `pct clone --full 0` rejects an explicit `--storage`, which Proxmox always inherits from the linked-clone source.
2. `certify:aster:d088a3edb473c9b9` (commit `9c571ca5`) failed during the local Pi release build: `npm run release:local` independently reran terminal-sensitive TUI tests even though only `--skip-check` was passed; `--skip-check` and `--skip-test` are separate flags.
3. `certify:aster:905c799fceb687eb` (commit `0bc38c11`) failed with `--skip-test` added: `release:local` also regenerates model catalogs from live provider APIs, which is non-deterministic and mutated the primary `~/code/pi-mono` checkout with 22 generated files; those files were restored to the pinned commit, and Pi installation was rebuilt as a detached Git worktree at the plan-pinned commit, compiling the already-committed generated catalogs and packing with `npm pack --ignore-scripts`, never touching the primary checkout.
4. `certify:aster:026a4fbe98c16df0` was superseded before use because `main` advanced past the bound commit; the exact-confirmation guard correctly refused it with no live mutation.
5. `certify:aster:3378fa20f5dca9f2` (commit `900d1d10`) failed in the post-deploy runtime check: a global `*/sessions/*` exclusion rule matched legitimate `@anthropic-ai/sdk/resources/beta/sessions` source directories shipped inside dependencies; the rule was scoped to the exact Pi harness path `harness/pi/sessions/` only.
6. `certify:aster:3bb5d1703b65c1ed` (commit `7b5a6e26`) failed on an undeclared `jq` dependency inside the disposable guest; the synthetic-auth verification was rewritten to use Python, already part of Aster's declared baseline.
7. `certify:aster:3b11133543bc8dec` (commit `5f8368ef`) reached the final canonical health check and failed there: Chromium, Xvfb, Neovim, tmux and Python had only ever been installed by hand on production Aster and were never captured in `bootstrap-prereqs.sh`. This is a genuine repository-level reconstruction gap, not an adapter defect — a from-scratch Aster clone could not pass its own declared health contract. `bootstrap-prereqs.sh` now installs `chromium`, `xvfb`, `neovim`, `python3` and `tmux` alongside the existing Pi-worker prerequisites, and prints their versions for evidence.

Each failed attempt's cleanup (disposable CT, linked volume, joined Tailscale device, local synthetic-auth/build artifacts) was independently verified absent before the ledger was archived `CLEAN` and the next correction was attempted.

## Aster result

Aster completed its live row on 2026-07-25 under exact confirmation `certify:aster:037f45b723fe1ca4` (commit `34c75012`). All phases passed, including the full canonical `hosts/aster/scripts/check.sh` health contract running end-to-end on the disposable clone. The ledger was independently archived `CLEAN`; full evidence, including all seven earlier safe failures and their fixes, is in [`ASTER-CERTIFICATION-2026-07-25.md`](../../history/certifications/2026-07-25-aster.md).

## Azalea pilot contract

Azalea is the first row to certify a real, non-destructive Restic **restore** and the first host created directly from an OS template rather than a pre-authenticated clone template. Its useful state is not identity: it is the actual production Content KiwiFS dataset restored from `rclone:gdrive_capsule:content`, plus a KiwiFS binary built from a pinned Gitea commit and verified by checksum before deployment.

`scripts/inventory/certification-adapters/azalea.sh`:

1. proves disposable CTID 9128 and hostname `azalea-cert` are absent, and that the pinned Debian 12 `os_template` exists on Daisy;
2. records production Azalea CT128's config and status as an immutable baseline; the adapter only ever reads it;
3. creates a single-use, ephemeral, preauthorized Tailscale auth key scoped to exactly this row (`scripts/tailscale/ts-authkey-create.py`), because this CT does not come from a pre-authenticated clone template;
4. creates CT9128 directly from the OS template through `pve-ct-provider`'s `CREATE_MODE=ostemplate` path (the same primitive `provision-host.sh` uses for an absent CT), authenticated by the disposable key;
5. resolves and records the joined device's stable Tailscale ID;
6. clones the pinned `j12zcontent` commit, builds the native KiwiFS binary with `just kiwi-build-native`, and verifies its SHA-256 against the reviewed `release.conf` checksum before it is ever pushed to the guest;
7. installs `restic` in the guest, pushes the verified binary, and stages a **read-only-scoped copy** of the existing production Restic password and rclone config — read once from production, written only inside the disposable guest, and shredded from the local worktree immediately after staging; production's own files are never modified;
8. proves the guest can read the real production snapshot list before writing anything;
9. restores the latest snapshot into a disposable-CT-local temporary path and proves at least one file was restored;
10. deploys the verified binary and the restored `serve-root` into the guest's own `/opt/daisy-apps/content` tree, then proves the binary reports the correct build tag and `index.md` is present — entirely inside the disposable clone;
11. verifies production CT128's configuration and status remained byte-identical throughout;
12. gracefully shuts down and destroys CT9128, deletes only the recorded Tailscale device, and revokes the disposable auth key regardless of whether it was consumed.

Two new reusable, offline-tested Tailscale helpers were added for this row:

- `scripts/tailscale/ts-authkey-create.py` — creates a short-lived (default 1h, capped at 24h), single-use (`reusable: false`), ephemeral, preauthorized key tagged `tag:newmachine`, writing key material only to a caller-supplied `0600` file and never to stdout;
- `scripts/tailscale/ts-authkey-revoke.py` — revokes only by exact stable key ID, treating an already-consumed single-use key's `404` as success rather than an error, so cleanup can never fail merely because the key did its one job.

Fixture coverage (`tests/inventory/test-ts-authkey-create.py`, `tests/inventory/test-ts-authkey-revoke.py`, `tests/inventory/test-azalea-certification-adapter.sh`) proves: out-of-range expiry refusal, secret material never printed, a full success path with a real simulated KiwiFS build/checksum and a real Restic restore landing files on a simulated guest filesystem, CTID collision refusal, safe cleanup after a simulated restore failure, and safe cleanup after a simulated auth-key revocation failure that still leaves the ledger visibly `CLEANUP-BLOCKED`.

### First live attempt and correction

The first approved attempt (`certify:azalea:733c39b9c62cf888`, commit `ce750c96`) failed at the very first preflight check, before any resource was created: the pinned Debian 12 OS template was no longer cached on Daisy's local storage (only Debian 13 remained). The adapter originally treated an absent template as a hard failure, but `ops/proxmox/lxc-app-host/provision-host.sh` already has the correct behavior for this exact situation: download the pinned template from the official Proxmox catalog into the node-local cache. The adapter was corrected to mirror that primitive exactly — `pveam update` then `pveam download` — which only populates a shared node-local template cache and mutates no production CT. Because zero resources had been created, cleanup was immediate and the ledger required no observed-state file to archive `CLEAN`. Offline fixtures now cover both a successful auto-download and a download failure that still refuses safely before any CT is created.

A second approved attempt (`certify:azalea:18c526ee44de2088`, commit `acbc59e4`) passed the template download, then failed creating the disposable auth key: the Tailscale API rejects a key `description` containing `:` with `HTTP 400 description had invalid characters`, and the plan confirmation token (`certify:azalea:<hash>`) contains two. The adapter now sanitizes the confirmation into the key description by replacing `:` with `-` before calling `ts-authkey-create.py`. Zero resources had been created at the point of failure, so cleanup was immediate. The offline fixture for `ts-authkey-create.py` now asserts no `:` ever reaches the real creation call, so this cannot regress silently.

A third approved attempt (`certify:azalea:1ec18f24e502a21c`, commit `a00c9307`) created and then safely revoked the disposable auth key, but failed before CT creation because the adapter invoked the workstation-oriented `just ai-up` wrapper from inside Daisy and `just` is not installed in Daisy's non-interactive root PATH. The provider's actual root-side primitive, `/root/pve-ct-provider/scripts/ct-up.sh`, was present and executable. The adapter now calls that primitive directly with the same reviewed environment. This is the correct topology: the adapter is already executing on the target Proxmox node, so the `just` wrapper's extra sync and SSH-back-to-self layer is unnecessary. Cleanup evidence confirmed the key was revoked and no CT, volume, device or other resource existed.

A fourth approved attempt (`certify:azalea:180d88e9bd875b31`, commit `8799bb3b`) successfully created CT9128 from the OS template, installed SSH and Tailscale, joined the tailnet, and obtained `192.0.2.20`. It then rejected the provider response because `pct create` writes filesystem progress to stdout before `ct-up.sh` emits its final JSON object; treating the complete stdout stream as a single JSON document was incorrect. Cleanup destroyed CT9128 and its ZFS subvolume and revoked the auth key, but initially left the joined Tailscale device because the adapter had not yet recorded its stable ID when JSON parsing failed. The cleanup gate correctly remained blocked. The device was then deleted explicitly by the stable API ID observed in the ledger, all categories were independently re-probed, and only then was the ledger archived `CLEAN`.

The adapter now extracts the last structurally valid provider status object (`ctid`, `name`, `node`, `tailscale_ip`) from mixed stdout. More importantly, immediately after the provider command returns — success or failure — it adopts any CTID and hostname that now exist as owned resources. This is safe because preflight proved both identities absent and the scoped provider call is their sole possible creator. A new fixture simulates provider failure after both CT creation and Tailscale join and proves cleanup still removes CT, device, key, volume and local artifacts even when no valid status JSON was returned.

A fifth approved attempt (`certify:azalea:ad8b64691ac13031`, commit `2e37999a`) passed provider creation, mixed-output parsing, stable Tailscale device ownership, the pinned KiwiFS build and checksum, and guest Restic installation. It failed while installing rclone because the official `rclone.org/install.sh` requires one of `unzip`, `7z` or BusyBox, while the minimal Debian guest had none. Cleanup removed CT9128, its subvolume, the exact Tailscale device, the auth key and all local artifacts; the ledger was archived only after every observed category was empty. The adapter now declares `unzip` in its guest bootstrap, and the fixture asserts that archive extraction support remains present whenever the rclone installer is used.

A sixth approved attempt (`certify:azalea:4716e8969dadda15`, commit `80bd7550`) completed CT creation, Tailscale join, KiwiFS build and checksum, rclone installation, production snapshot listing, and a real isolated restore of snapshot `5f4f0de5` containing 159 files. Deployment then failed because the adapter looked for `serve-root` directly under the original application path, while Azalea's declared `prepare-backup-source.sh` intentionally stores it under `/opt/daisy-apps/content/backup-source/serve-root`; the minimal guest also needed `rsync` for the deployment copy. Cleanup again removed every disposable resource. The adapter now follows the canonical backup-source layout exactly and declares `rsync`; fixtures model and assert both.

### Production access surface for this row

Unlike every previous row, Azalea's adapter reads two production secrets (the Restic password and rclone OAuth config) directly from the running production CT during the row. This is a deliberate, minimal-scope choice: these are the exact same files the production backup timer already reads locally, no different credential path is introduced, and every write of that material happens only inside the disposable CT or a `0600` temp file that is shredded before the row completes. Production's files are read, never opened for write, by this adapter.

### Successful live row — 2026-07-26

Azalea completed its live row under exact confirmation `certify:azalea:b883150ccdc3ff2e` (commit `f3a67638`). All phases passed, including the pinned KiwiFS build/checksum, real Tailscale join, production snapshot listing, isolated restore of snapshot `5f4f0de5` with 159 files, canonical backup-source deployment, health checks, production immutability and cleanup. CT9128, its volume, the exact Tailscale device, auth key, staged credentials, restored data and local build artifacts were independently verified absent. The ledger was archived `CLEAN`; full evidence is in [`AZALEA-CERTIFICATION-2026-07-26.md`](../../history/certifications/2026-07-26-azalea.md).

## Bellflower pilot contract

Bellflower is the first row combining a multi-container runtime with sensitive restored sessions. Production runs Tuwunel and `mautrix-gmessages` through nerdctl, but the live Google Messages session must never be started twice during certification. The repository previously called deployment “external”; read-only audit identified the exact versioned source in the Matrix repository, including checksum-bound container-runtime setup and isolated-stack scripts. The currently reviewed source is commit `9272d6da5d69d180f30f0986ca482339d3c7ec7d`.

`scripts/inventory/certification-adapters/bellflower.sh` therefore separates restore proof from runtime proof:

1. linked-clone stopped Seedling template CT106 to disposable CT9116 (`bellflower-cert`) on Crocus;
2. add only the clone's required containerd features (`nesting`, `keyctl`, `fuse`), start it, prove a real Tailscale join and record the device by stable ID;
3. clone the exact reviewed Matrix source commit and verify SHA-256 for both `setup-container-runtime.sh` and `run-isolated-stack.sh`;
4. run the versioned runtime apply path against `/opt/matrix-cert`, not production's `/opt/matrix` namespace;
5. read the existing backup credentials once from production CT116, stage them only inside CT9116, list the real repository and restore the latest tagged snapshot under `/var/tmp/bellflower-cert-<plan>-restore`;
6. validate every manifest hash, the RocksDB shape, SQLite immutable integrity, appservice/config/registration presence, login JSON validity and exclusion of logs/WAL/SHM through `validate-restored-backup.py`;
7. never start the restored production session; instead start a completely separate synthetic Tuwunel + gmessages stack under `/opt/matrix-cert`, with synthetic `cert.invalid` identity and no production Google login, and prove both HTTP liveness endpoints plus container restart persistence;
8. prove production CT116's Proxmox configuration, status and both production container IDs/statuses remain identical, and prove source template CT106 remains stopped and unchanged;
9. remove synthetic containers, restore data, credential staging and runtime files, gracefully shut down and destroy CT9116, delete only the recorded Tailscale device, and independently prove all categories empty.

Offline tests cover restore-manifest success, checksum tampering, forbidden WAL presence, full adapter success, CTID collision, runtime interruption, restore failure and cleanup failure. Secret values are never printed or used by the synthetic runtime.

### First live attempt and correction — 2026-07-26

The first approved attempt (`certify:bellflower:796606833118839c`, infra commit `4adebb6b`) completed the linked clone, genuine Tailscale join, container-runtime installation, real restore of snapshot `ae0136f0` (713 validated files, 19 SQLite tables and three login JSON documents), and removed every disposable resource during cleanup. It failed only when starting the separate synthetic stack: `run-isolated-stack.sh` set `REMOTE_ROOT=/opt/matrix-cert` locally but did not propagate that variable to `configure-generated-config.sh`, which therefore fell back to `/opt/matrix`. The actual defect was fixed in the Matrix source repository rather than hidden in the certification adapter: Matrix commit `9b6cd341` now propagates `REMOTE_ROOT` in both isolated and shared-core flows and includes a regression script check. Infra policy pins that corrected commit and its new script checksum.

The second approved attempt (`certify:bellflower:70fdd30a746df76d`, infra commit `e4c70227`) again completed and validated the real restore, then started both synthetic containers. Tuwunel and the bridge disagreed on domain: the caller selected `cert.invalid`, but `GMESSAGES_DOMAIN` was not passed into config generation, so the bridge registration remained `poc.local` and Tuwunel correctly rejected appservice registration. Matrix commit `9272d6da` now propagates the synthetic domain alongside `REMOTE_ROOT`, with its regression check strengthened accordingly. Cleanup was independently empty before this retry was prepared.

### Successful live row — 2026-07-26

Bellflower completed its live row under exact confirmation `certify:bellflower:59cd57c36dc7505a` (infra commit `32ab0322`, Matrix commit `9272d6da`). The real snapshot `ae0136f0` restored and validated 713 files, 19 SQLite tables, one appservice and three login JSON documents. The restored production session was never started; a separate `cert.invalid` stack passed Tuwunel and gmessages liveness plus restart persistence. Production CT116 and both production container IDs remained identical, Seedling CT106 remained stopped and unchanged, and every disposable resource was independently absent. Full evidence is in [`BELLFLOWER-CERTIFICATION-2026-07-26.md`](../../history/certifications/2026-07-26-bellflower.md).

## Calendula pilot contract

Calendula owns scheduled reminders whose restored rows must never execute during certification. The successful 2026-07-26 row historically pinned the `reminderd` repository at commit `6d038d2efe470e00ea98b7bc9281b84c62bc5b0b`, with binary SHA-256 `8d3407f49d3f0fa6bc920faffc14b18923a2242ba34bbfb67fd273ca869dbd24`; those values remain evidence of that run. The active reconstruction policy now pins the renamed `mimiremind` repository at commit `f0cd3102d6361a0b9ea681b8495045712b0d93be`, built reproducibly with Go `1.26.3` for Linux amd64 using `CGO_ENABLED=0`, `-trimpath`, `-buildvcs=false` and stripped output. Two clean builds produced SHA-256 `9636d73b7760993205747fb70dcb0d2d300f8cd3ab2618ad4983113641cfbcd9`.

`scripts/inventory/certification-adapters/calendula.sh`:

1. full-clones Seedling CT106 to disposable CT9110 (`calendula-cert`) on Crocus, matching Calendula's declared full-clone placement;
2. starts the clone, proves a real Tailscale join and records its stable device ID;
3. clones the exact source commit, builds the deterministic binary and refuses a checksum mismatch;
4. reads backup credentials once from production CT110, stages them only inside CT9110, lists the real repository and restores the latest tagged snapshot under an isolated path;
5. validates the restored SQLite database and manifest in immutable read-only mode, including integrity, `reminders` schema, page count, table count and byte size;
6. never starts the restored reminder database; instead deploys the verified binary as `reminderd-cert.service` under `/opt/reminderd-cert`, bound to `127.0.0.1:18787` with an isolated synthetic database and inert notification targets;
7. creates a synthetic reminder dated 2099, restarts the service, then proves the reminder persisted and remains scheduled — exercising API, SQLite and systemd without delivering anything;
8. proves production CT110's config/status/service PID and Seedling CT106 remain unchanged;
9. removes service, synthetic DB, restored data, credentials and build artifacts, destroys CT9110 and deletes only the owned Tailscale device.

Offline tests cover restore validation, manifest mismatch, missing data, success, CTID collision, restore failure and cleanup failure. The unrelated concurrent Mimosa worktree remains untouched.

### Successful live row — 2026-07-26

Calendula completed its live row under exact confirmation `certify:calendula:69d047c1da93e423` (commit `fff45df9`). Snapshot `af281c76` restored and validated the production SQLite database without starting it. A separately built checksum-pinned reminderd binary created a synthetic 2099 reminder, restarted, and proved SQLite persistence without sending any notification. Production CT110 and Seedling CT106 remained unchanged; CT9110, its volume, Tailscale device, restore data, credentials and build artifacts were independently absent. Full evidence is in [`CALENDULA-CERTIFICATION-2026-07-26.md`](../../history/certifications/2026-07-26-calendula.md).

## Camellia pilot contract

Camellia is stateless but couples static content, Caddy routing, Cloudflare DNS challenge secrets and an upstream API. Before adapter work, its declared `apply.sh` was not executable from Git: it referenced Caddy and alerting files at the host root although they live under `services/j12z-admin/`, and installed `xcaddy@latest`. Commit `e7c6d305` repaired the workload paths, pinned xcaddy `v0.4.6` with Caddy `v2.11.3`, and added a localhost-only certification Caddyfile.

`scripts/inventory/certification-adapters/camellia.sh` full-clones Seedling to CT9114, proves a real Tailscale join, structurally validates the SOPS manifest without decrypting production values, installs stock Caddy and a synthetic localhost API, serves bootstrap static content under `/srv/j12z-admin-cert`, and verifies `/`=200, `/api/health`=200, `/api/me/wallet`=401, security headers and immutable asset delivery. It never touches Cloudflare DNS, requests a certificate or reads production secrets. Production CT114/Caddy and source CT106 must remain identical before cleanup destroys CT9114 and its stable-ID Tailscale device.

Camellia completed its live row under exact confirmation `certify:camellia:7625b6704c0b7928` at commit `612e98e5`. The disposable CT9114 proved a real Tailscale join and the tracked localhost-only Caddy/static/API contract without decrypting production secrets or touching Cloudflare. Production CT114 and Seedling CT106 remained unchanged; CT9114, its volume, synthetic runtime, local artifacts and stable-ID Tailscale device were independently absent. Full evidence is in [`CAMELLIA-CERTIFICATION-2026-07-26.md`](../../history/certifications/2026-07-26-camellia.md).

Carnation completed its live row under exact confirmation `certify:carnation:66747f1a3b05dbb7` at commit `02be3848`, after two clean earlier failures exposed and fixed two real Matrix Instagram bridge defects (`REMOTE_ROOT` and `META_INSTAGRAM_DOMAIN` were not propagated into the isolated bridge configuration, matching the equivalent gmessages fixes) and one infra-side adapter defect (production `nerdctl` inspection needed a login shell PATH). The disposable CT9119 proved a real Tailscale join, a real isolated Restic restore, and a real synthetic Tuwunel/mautrix-meta runtime that never touched production Instagram/Matrix state. Production CT119 and Seedling CT106 remained unchanged; CT9119, its device, restored data, credentials and build artifacts were independently absent after every attempt. Full evidence is in [`CARNATION-CERTIFICATION-2026-07-27.md`](../../history/certifications/2026-07-27-carnation.md).

Clover completed its live row under exact confirmation `certify:clover:374b14f3f60314ae` at commit `ccfd1af6` on its first attempt. CT9115 verified the official CLIProxyAPI `v7.1.19` release checksum, performed a real isolated Restic restore of production config/auth, and proved a synthetic instance with a fixture API key and empty auth directory reached health without ever loading the restored production credentials. Production CT115 and Seedling CT106 remained unchanged; CT9115, its device, restored data, credentials, the downloaded release archive and local artifacts were independently absent. Full evidence is in [`CLOVER-CERTIFICATION-2026-07-27.md`](../../history/certifications/2026-07-27-clover.md).

## Next step

With Clover certified `PASS`, regenerate the deterministic matrix and advance to its next `PENDING` host.

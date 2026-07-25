# Aster reconstruction certification — 2026-07-25

Issue: #627

Result: **PASS-NO-RESTORE**

Aster is stateless for fleet-certification purposes: it is a long-lived sandbox AI/browser worker with no `backup.required` obligation. Per-task workspaces under `/srv/pi-worker/runs` are explicitly ephemeral by design. This row certifies full worker reconstruction — package baseline, Pi installation, curated runtime/auth layout and the canonical health contract — with no application dataset to restore.

## Certified path

The adapter reproduced the repository's declared Aster provisioning path without mutating production CT112:

1. validated stopped Seedling template CT106 on Crocus;
2. linked-cloned it to disposable CT9112, hostname `aster-cert`, on Crocus;
3. explicitly started the clone (Proxmox `--restart` does not start an initially-stopped clone);
4. proved a genuine Tailscale join (`BackendState: Running`, online, assigned IPs) and recorded the joined device by stable ID;
5. ran `bootstrap-prereqs.sh` to install the full worker package baseline;
6. built Pi from a detached Git worktree pinned to the exact reviewed commit, packed with `npm pack --ignore-scripts`, and installed it in an isolated `/opt/pi`;
7. synchronized the curated `agents` runtime from an exact reviewed source commit archive, using only a generated `0600` empty `{}` auth document and empty OAuth directory — no production credentials ever touched the clone;
8. ran the full canonical `hosts/aster/scripts/check.sh` health contract inside the guest and it passed completely;
9. verified production Aster CT112's configuration and status were byte-identical before and after;
10. gracefully shut down and destroyed CT9112, and deleted only the recorded Tailscale device after independent hostname re-verification;
11. independently proved the CT, its volume, the Tailscale device and every local working artifact were absent.

## Live attempts and corrections

Seven earlier approved attempts failed safely, each with cleanup independently verified and archived `CLEAN` before the next correction:

1. `certify:aster:87ce29e0b3a32562` (`3e4eb933`) — `pct clone --full 0` rejects an explicit `--storage` for a linked clone.
2. `certify:aster:d088a3edb473c9b9` (`9c571ca5`) — `npm run release:local` reran terminal-sensitive TUI tests; `--skip-check` and `--skip-test` are independent flags.
3. `certify:aster:905c799fceb687eb` (`0bc38c11`) — `release:local` also regenerates model catalogs from live provider APIs, mutating the primary Pi checkout; installation was rebuilt as a detached, commit-pinned Git worktree build with no network catalog regeneration.
4. `certify:aster:026a4fbe98c16df0` — superseded before use because `main` advanced past the bound commit; the exact-confirmation guard refused it with no mutation.
5. `certify:aster:3378fa20f5dca9f2` (`900d1d10`) — a global `*/sessions/*` exclusion incorrectly matched legitimate `@anthropic-ai/sdk` source directories; scoped to `harness/pi/sessions/` only.
6. `certify:aster:3bb5d1703b65c1ed` (`7b5a6e26`) — the adapter invoked undeclared `jq` inside the guest; synthetic-auth verification now uses Python, already part of Aster's baseline.
7. `certify:aster:3b11133543bc8dec` (`5f8368ef`) — reached the final health check and failed there: Chromium, Xvfb, Neovim, tmux and Python had only ever been installed by hand on production Aster and were never captured in `bootstrap-prereqs.sh`; a from-scratch clone could not pass its own declared contract. This was a genuine repository reconstruction gap, fixed by adding the full package set to `bootstrap-prereqs.sh`.

## Successful approved attempt

Commit: `34c75012d6f77a9b459cb19757fc1eea8d7b7689`

Confirmation: `certify:aster:037f45b723fe1ca4`

Ledger:

```text
~/.local/state/infra/fleet-certification/history/2026-07-25T185222+0000-aster.json
```

All recorded phases passed:

- `preflight`;
- `clone`;
- `start`;
- `boot`;
- `tailscale_join`;
- `bootstrap`;
- `pi_install`;
- `runtime_sync`;
- `synthetic_secrets`;
- `health`;
- `production_immutable`;
- `shutdown`.

The full canonical `hosts/aster/scripts/check.sh` contract — Proxmox status, Tailscale identity, Chromium, Xvfb, Neovim, tmux, Python, all Pi-worker prerequisites, Pi CLI and package presence, complete curated runtime layout, auth symlinks and permissions, runtime exclusions, model-list smoke, and tmux server usability — passed entirely on the disposable clone.

## Independent cleanup proof

After the successful run:

- the active ledger was absent;
- CTID 9112 was available again cluster-wide;
- no `subvol-9112-*` volume existed on Crocus;
- no Tailscale peer named `aster-cert` existed;
- Seedling CT106 remained stopped and unchanged as a template;
- production Aster CT112 remained running with its original config digest;
- the local certification working directory (build worktree, synthetic auth, archived runtime) was fully removed;
- the primary `~/code/pi-mono` checkout remained clean at the pinned commit;
- the cleanup gate archived the ledger with `status: CLEAN`.

No Nix command, production restore, Notion mutation, Poppy Tailscale mutation or unrelated infrastructure mutation was performed.

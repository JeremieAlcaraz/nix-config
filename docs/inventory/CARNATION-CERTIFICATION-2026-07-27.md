# Carnation reconstruction certification — 2026-07-27

Issue: #627

Result: **PASS**

Carnation is certified with a real isolated Restic restore and a separate synthetic Matrix Instagram bridge runtime. Restored production Instagram/Matrix state was validated but never started against the real appservice.

## Certified path

1. validated stopped Seedling template CT106 and running production Carnation CT119;
2. linked-cloned Seedling to disposable CT9119, hostname `carnation-cert`, on Crocus, matching Carnation's declared linked-clone placement and `nesting=1,keyctl=1,fuse=1` features;
3. started the clone, proved a genuine Tailscale join and recorded the device by stable API ID;
4. installed containerd/nerdctl from the pinned Matrix `setup-container-runtime.sh` and synced the versioned `mautrix-meta` Instagram bridge recipe from Matrix commit `3c2b2779`;
5. read production Restic/rclone credentials once, staged them only inside CT9119, listed the real `carnation-matrix-instagram` repository and restored the latest snapshot into an isolated path;
6. validated the restored state offline: manifest hashes, SQLite integrity `ok` with 39 tables, config/registration presence, and two valid login JSON session documents;
7. never started the restored production database; ran an isolated Tuwunel homeserver plus the pinned `mautrix-meta:v26.06` Instagram bridge under `/opt/matrix-cert`, bound to `127.0.0.1` with domain `cert.invalid` and a fresh appservice registration;
8. proved the synthetic bridge became healthy: Tuwunel `/_matrix/client/versions` responded and the bridge's `/_matrix/mau/live` endpoint responded after real appservice registration;
9. proved production CT119's config, status and `matrix-meta-instagram` container identity/state remained identical throughout;
10. proved Seedling CT106 remained stopped and unchanged;
11. removed the synthetic containers, restored data, credentials and build artifacts, gracefully shut down and destroyed CT9119, deleted only its recorded Tailscale device, and independently proved every cleanup category absent.

## Source defects found and fixed

Reconstruction from Git exposed two real defects in the Matrix Instagram bridge scripts, both already known from the equivalent gmessages bridge:

1. `bash bridges/meta-instagram/ct/run-isolated-stack.sh` never forwarded `REMOTE_ROOT` into `configure-generated-config.sh`, so the first live attempt wrote `data/config.yaml` under the durable `/opt/matrix` tree instead of the isolated `/opt/matrix-cert` clone root. Fixed in commit `9e9f8afa` (propagate `REMOTE_ROOT`).
2. `META_INSTAGRAM_DOMAIN` was forwarded to Tuwunel as `TUWUNEL_SERVER_NAME` but never forwarded to `configure-generated-config.sh`, so the bridge kept the default `poc.local` domain while Tuwunel served `cert.invalid`, causing `as_token was accepted, but the /register request was not` and a `400` from the homeserver. Fixed in commit `3c2b2779` (propagate `META_INSTAGRAM_DOMAIN`).

Both fixes were made at the source in the `matrix` repository rather than worked around in the certification adapter, matching the precedent set for Bellflower/gmessages.

A separate infra-side defect was found and fixed before any adapter run: `hosts/carnation/scripts/apply.sh`-adjacent production `nerdctl` inspection calls in the adapter used a bare `pct exec` without a login shell, and Carnation's production CT has `/usr/local/bin` (where `nerdctl` lives) only on the login-shell `PATH`. Fixed by wrapping those calls in `sh -lc`.

## Confirmation handling

Two earlier live attempts failed cleanly and did not block later work:

- `certify:carnation:b60b667156a1c9a4` (commit `fc0e51a7`) failed at exit 127 before creating any owned resource because production `nerdctl` inspection used a bare `pct exec`. The empty `CLEANUP-BLOCKED` ledger was independently verified empty and archived `CLEAN`. Fixed in commit `9e83a804`.
- `certify:carnation:b12a6e6cf9a21119` (commit `9e83a804`) passed clone/boot/Tailscale/restore but failed synthetic runtime configuration due to the `REMOTE_ROOT` propagation defect. The adapter's own trap-based cleanup destroyed CT9119 and its Tailscale device before the harness marked the ledger `CLEANUP-BLOCKED`; the empty observed-state document was independently verified and the ledger archived `CLEAN`. Fixed in commit `15d8872e` (pinning Matrix commit `9e9f8afa`).
- `certify:carnation:4f6aa150203cfb5d` (commit `15d8872e`) passed clone/boot/Tailscale/restore/runtime_apply but failed appservice registration due to the `META_INSTAGRAM_DOMAIN` propagation defect. Cleanup again ran to completion via the adapter's trap, was independently verified empty, and the ledger was archived `CLEAN`. Fixed in commit `02be3848` (pinning Matrix commit `3c2b2779`).

## Successful approved attempt

Commit: `02be38483c7cd5ef4ed34805f89e82790cbc3602`

Confirmation:

```text
certify:carnation:66747f1a3b05dbb7
```

Ledger:

```text
~/.local/state/infra/fleet-certification/history/2026-07-27T071840+0000-carnation.json
```

All phases passed:

- `preflight`;
- `clone`;
- `start`;
- `boot`;
- `tailscale_join`;
- `runtime_apply`;
- `restore_credentials_staged`;
- `restore`;
- `synthetic_runtime`;
- `health`;
- `production_immutable`;
- `source_immutable`;
- `shutdown`.

## Independent cleanup proof

After the successful run:

- the active ledger was absent;
- CTID 9119 was available cluster-wide;
- no Tailscale peer named `carnation-cert` existed;
- production CT119 remained running with digest `1fe84a5635fc588acc4c5e38d6c95d1ec70b968c`;
- Seedling CT106 remained stopped with digest `2650483d1711dde2b7f8810c06ce6b94239ac6d0`;
- restored data, backup credentials, synthetic containers and local build artifacts were absent;
- the cleanup gate archived the ledger with `status: CLEAN`.

No restored production Instagram/Matrix session was executed against the real appservice. No production restore, production write, Nix command, Notion mutation, Poppy Tailscale mutation or unrelated infrastructure mutation was performed.

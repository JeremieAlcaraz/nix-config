# Bellflower reconstruction certification — 2026-07-26

Issue: #627

Result: **PASS**

Bellflower is certified with a real isolated restore of its Matrix Google Messages state and a separate synthetic runtime proof. Restored production Google Messages sessions were never started, avoiding duplicate external activity.

## Certified path

1. validated stopped Seedling template CT106 and production Bellflower CT116;
2. linked-cloned Seedling to disposable CT9116, hostname `bellflower-cert`, on Crocus;
3. applied the clone-only container runtime features (`nesting`, `keyctl`, `fuse`), started it, proved a genuine Tailscale join and recorded the device by stable API ID;
4. cloned Matrix source commit `9272d6da5d69d180f30f0986ca482339d3c7ec7d` and verified SHA-256 for its runtime setup and isolated-stack scripts;
5. installed containerd/nerdctl and synchronized versioned gmessages files under isolated namespace `/opt/matrix-cert`;
6. read production backup credentials once, staged them only inside CT9116, listed the real repository and restored snapshot `ae0136f0` under a disposable path;
7. validated 713 manifest entries, every file hash, RocksDB structure, SQLite immutable integrity with 19 tables, one appservice registration and three login JSON documents, while confirming logs and WAL/SHM files were excluded;
8. never started the restored production data; instead created a separate `cert.invalid` synthetic Tuwunel + gmessages stack under `/opt/matrix-cert` and proved both containers, both HTTP liveness endpoints and bridge restart persistence;
9. proved production CT116's configuration, status and both production container IDs/statuses remained identical;
10. proved source template CT106 remained stopped and unchanged;
11. removed synthetic containers, restored data, staged credentials and runtime files, gracefully shut down and destroyed CT9116, deleted only the recorded Tailscale device and removed local artifacts;
12. independently proved CTID 9116, `subvol-9116-*`, `bellflower-cert`, secret staging and local work directories absent.

## Safe failed attempts and corrections

Two earlier approved attempts failed safely and were archived `CLEAN` before retry:

1. `certify:bellflower:796606833118839c` (infra `4adebb6b`) — restore validation passed, but Matrix `run-isolated-stack.sh` did not propagate `REMOTE_ROOT`, causing config generation to fall back to `/opt/matrix`. Matrix commit `9b6cd341` fixed both isolated and shared-core flows.
2. `certify:bellflower:70fdd30a746df76d` (infra `e4c70227`) — both synthetic containers started, but Tuwunel used `cert.invalid` while bridge config remained `poc.local`; Matrix commit `9272d6da` propagates `GMESSAGES_DOMAIN` and strengthens the regression check.

These were source-level defects, not adapter workarounds. Production was never mutated and every disposable resource was removed after both failures.

## Successful approved attempt

Infra commit: `32ab032213e4d241077edd11bf03aeb148afbaea`

Matrix source commit: `9272d6da5d69d180f30f0986ca482339d3c7ec7d`

Confirmation: `certify:bellflower:59cd57c36dc7505a`

Ledger:

```text
~/.local/state/infra/fleet-certification/history/2026-07-26T125719+0000-bellflower.json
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
- CTID 9116 was available cluster-wide;
- no `subvol-9116-*` volume existed on Crocus;
- no Tailscale peer named `bellflower-cert` existed;
- production CT116 remained running with digest `de52fcfd7317f326df1a470973eeaeba9620c330`;
- Seedling CT106 remained stopped with digest `2650483d1711dde2b7f8810c06ce6b94239ac6d0`;
- restored data, runtime files, backup credentials and local source checkout were absent;
- the cleanup gate archived the ledger with `status: CLEAN`.

No restored production session was started. No production restore, production write, Nix command, Notion mutation, Poppy Tailscale mutation or unrelated infrastructure mutation was performed.

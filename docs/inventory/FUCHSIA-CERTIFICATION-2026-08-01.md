# Fuchsia reconstruction certification — 2026-08-01

Issue: #627

Result: **PASS**

Fuchsia is certified from the stopped Crocus Seedling template with a linked clone, a real isolated Restic restore, offline Matrix state validation, and a separate synthetic Tuwunel + mautrix-meta runtime. Restored production state was never started, and production CT117 remained byte-identical throughout the successful attempt.

## Source defect found and corrected

The first live attempt completed clone, Tailscale join, runtime bootstrap, real Restic restore and offline restore validation, then failed before starting the synthetic runtime. `bridges/meta/ct/run-isolated-stack.sh` synchronized files under the requested disposable `REMOTE_ROOT=/opt/matrix-cert`, but did not propagate `REMOTE_ROOT` to `configure-generated-config.sh`; configuration therefore fell back to `/opt/matrix` and failed closed.

The defect was corrected in the `matrix` repository:

```text
d392468e fix(meta): propagate isolated runtime root to config generation
```

A regression check now requires explicit `REMOTE_ROOT` and `META_DOMAIN` propagation. Infra pins that exact source commit and checksum-verifies both runtime scripts before use.

The failed attempt was archived only after cleanup independently proved CT9117, its ZFS volume, Tailscale device, staged credentials and local work directory absent:

```text
~/.local/state/infra/fleet-certification/history/2026-08-01T165446+0000-fuchsia.json
```

## Certified path

1. verified stopped Seedling template CT106 and captured its full source configuration;
2. captured production Fuchsia CT117 config, status and running `matrix-meta` container identity;
3. created linked clone CT9117, hostname `fuchsia-cert`, without a storage override;
4. enabled only the disposable clone's required `nesting`, `keyctl` and `fuse` features and kept `onboot=0`, `protection=0`;
5. verified a genuine Tailscale online join and recorded the test device by stable API ID;
6. cloned matrix source commit `d392468e13a1493ccebd638e0e62bdb04232b2b6` and checksum-verified the setup and synthetic runtime scripts;
7. installed the container runtime and synchronized the versioned Meta bridge recipe under `/opt/matrix-cert`;
8. read the production Restic password and rclone configuration once, staged them mode `0600` only inside CT9117 and shredded local plaintext copies immediately after push;
9. listed and restored the real `rclone:gdrive_crocus:fuchsia-matrix-meta` snapshot `e53e2644` into `/var/tmp/fuchsia-cert-c6e816723d5eb6f8-restore`;
10. validated 1,333 manifest entries and checksums, Tuwunel RocksDB shape, 39 SQLite tables with integrity `ok`, three login JSON files, appservice/config/registration presence and exclusion of logs/WAL/SHM;
11. kept restored production data offline and separately ran fresh synthetic Tuwunel and mautrix-meta state under `/opt/matrix-cert` with domain `cert.invalid`;
12. proved Tuwunel client versions and the Meta bridge liveness endpoint, including container recreation with persistent synthetic state;
13. proved production CT117 and source template CT106 remained unchanged;
14. removed synthetic containers, restored data and staged credentials, gracefully shut down and destroyed CT9117, deleted only the recorded Tailscale device and independently verified every cleanup category empty.

## Successful approved attempt

Infra commit:

```text
addef6971e6cfcd623d2b9517bcf82cf3b2c9932
```

Matrix source commit:

```text
d392468e13a1493ccebd638e0e62bdb04232b2b6
```

Confirmation:

```text
certify:fuchsia:c6e816723d5eb6f8
```

Ledger:

```text
~/.local/state/infra/fleet-certification/history/2026-08-01T170808+0000-fuchsia.json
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

## Independent cleanup and immutability proof

After the successful run:

- no active certification ledger existed;
- CTID 9117 was available cluster-wide;
- no `local-zfs` volume containing `subvol-9117-` existed;
- no Tailscale device named `fuchsia-cert` existed;
- no Fuchsia work directory or Crocus staging file remained;
- production CT117 remained running with unchanged config digest `d744c37fb645ee834e3ca9a3ef3dbe9e95202562`;
- production config captures shared SHA-256 `5e4e824d6e6988386ef0a68305df6cc05170595ebed34d1c00efad34085765fd` before and after;
- production runtime captures shared SHA-256 `3a7c0f6b99e7c1f43b2b2d730234095ab755b44b3d7759928e01f2e9afe6d41d` before and after;
- Seedling CT106 remained stopped and unchanged.

No production restore, restored production runtime, production write, Nix command, Notion mutation, Poppy Tailscale mutation or unrelated infrastructure mutation was performed.

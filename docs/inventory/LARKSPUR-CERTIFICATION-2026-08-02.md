# Larkspur reconstruction certification — 2026-08-02

Issue: #627

Result: **PASS**

Larkspur is certified from the stopped Crocus Seedling template with a linked clone, a real isolated Restic restore of the production Matrix core snapshot, offline manifest/RocksDB/appservice/TLS/Element validation, and a separate synthetic Tuwunel + TLS proxy + Element Web runtime. Restored production state was never started, and production CT118 remained byte-identical throughout the successful attempt.

## Source defects found and corrected

The first two live attempts completed clone, Tailscale join, runtime bootstrap, real Restic restore and offline restore validation, then failed before the synthetic runtime became reachable. `matrix-core/ct/run-core-stack.sh` hardcoded the production Tailscale hostname (`host.tailnet.example`) into `MATRIX_CORE_PRIVATE_URL`, both through a one-time migration block that always rewrote it and through `matrix-core/.env.example`'s own default value. A disposable clone cannot resolve that production-only DNS name, so the TLS proxy startup probe failed.

Both defects were corrected in the `matrix` repository:

```text
a6d0bc50 fix(matrix-core): stop hardcoding production Tailscale hostname in migration
3f965571 fix(matrix-core): default MATRIX_CORE_PRIVATE_URL empty in the example
```

Both fixes were verified as no-ops against the live production `.env`, which already has its own correct value and never re-copies `.env.example`. A disposable clone now falls back to `http://${TS_IP}:${TUWUNEL_HTTP_PORT}`, deriving the value from its own Tailscale identity.

The two failed attempts were archived only after cleanup independently proved CT9118, its ZFS volume, Tailscale device and staged credentials absent:

```text
~/.local/state/infra/fleet-certification/history/2026-08-02T174151+0000-larkspur.json
~/.local/state/infra/fleet-certification/history/2026-08-02T175013+0000-larkspur.json
```

## Certified path

1. verified stopped Seedling template CT106 and captured its full source configuration;
2. captured production Larkspur CT118 config, status and Tuwunel/TLS-proxy/Element-Web container identities;
3. created linked clone CT9118, hostname `larkspur-cert`, without a storage override, `onboot=0`, `protection=0`;
4. verified a genuine Tailscale online join and recorded the test device by stable API ID;
5. cloned matrix source commit `3f965571e67d35fc7f460b2844b3120d61eda2e8` and checksum-verified the setup and synthetic runtime scripts;
6. installed the container runtime and synchronized the versioned matrix-core recipe under `/opt/matrix-cert`;
7. read the production Restic password and rclone configuration once, staged them mode `0600` only inside CT9118 and shredded local plaintext copies immediately after push;
8. listed and restored the real `rclone:gdrive_crocus:larkspur-matrix-core` snapshot `dfbed2fb` into an isolated path;
9. validated 1,802 manifest entries and checksums, Tuwunel RocksDB shape, all three appservice registrations (`gmessages.yaml`, `meta-instagram.yaml`, `meta.yaml`), the admin session JSON, the TLS proxy cert/key/config and Element Web files;
10. kept restored production data offline and separately ran fresh synthetic Tuwunel, TLS proxy and Element Web state under `/opt/matrix-cert` with a generated admin user and self-signed certificate;
11. proved Tuwunel client versions, the HTTPS Element Web config endpoint and the HTTPS homeserver diagnostic endpoint all responded successfully;
12. proved production CT118 and source template CT106 remained unchanged;
13. removed synthetic containers, restored data and staged credentials, gracefully shut down and destroyed CT9118, deleted only the recorded Tailscale device, and independently verified every cleanup category empty.

## Successful approved attempt

Infra commit:

```text
6f16be2638cec3da735b4eb41e0a615b1c32b5b1
```

Matrix source commit:

```text
3f965571e67d35fc7f460b2844b3120d61eda2e8
```

Confirmation:

```text
certify:larkspur:d74ecfbb167269f5
```

Ledger:

```text
~/.local/state/infra/fleet-certification/history/2026-08-02T180306+0000-larkspur.json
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
- CTID 9118 was available cluster-wide;
- no `local-zfs` volume containing `subvol-9118-` existed;
- no Tailscale device named `larkspur-cert` existed;
- no Larkspur work directory or Crocus staging file remained;
- production CT118 remained running with the same PID (`232574`) and unchanged config digest `bfdbe41d04758fbd5d67e3e5d02897d1dfe0adc4`;
- production config captures shared SHA-256 `9ca95202e7b2be78a1e86f2087ff773b18c25d3d9876066bd3c7d75264c70846` before and after;
- production runtime captures shared SHA-256 `edcbe75c88514d990d555ec2892f51459aad0ed8ad3361bb6295e952a3882773` before and after;
- Seedling CT106 remained stopped and unchanged.

No production restore, restored production runtime, production write, federation traffic, Nix command, Notion mutation, Poppy Tailscale mutation or unrelated infrastructure mutation was performed.

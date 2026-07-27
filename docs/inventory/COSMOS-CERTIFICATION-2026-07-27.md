# Cosmos reconstruction certification — 2026-07-27

Issue: #627

Result: **PASS**

Cosmos is certified with a real isolated Restic restore, offline PocketBase database validation, and a separate synthetic OSS Observatory runtime. Restored production data was never started; the runtime proof used a fresh PocketBase data directory, disposable credentials, and localhost-only listeners.

## Certified path

1. validated running production Cosmos CT127 and captured its Proxmox config plus `oss.service` / `oss-ops.service` PID and state;
2. created disposable Debian 12 CT9127, hostname `cosmos-cert`, on Daisy from the declared OS template and `local-zfs`, with the declared 2 cores, 2048 MB RAM and 24 GB disk;
3. joined the disposable CT to Tailscale with a short-lived single-use ephemeral key and recorded the device by stable API ID;
4. cloned OSS Observatory at pinned commit `0f875cce44a50edc279742626a35621b9b66838a`, installed dependencies, validated templates and built the frontend;
5. installed PocketBase `0.38.1` through the source-pinned installer and verified the linux/amd64 archive SHA-256 `aef37fd0dac37885aa5d2523ca246e50a6c8e2917156ad14a896531d3d50bd2c`;
6. read production Restic/rclone credentials once, staged them only inside CT9127, listed the real `rclone:gdrive_capsule:oss` repository and restored snapshot `a15b8f2f` into an isolated path;
7. validated the restored production state offline: both SQLite databases passed `integrity_check`, the primary database contained 14 tables including the `items` collection, and no stale WAL/SHM files were present;
8. never started the restored production databases or loaded production PocketBase credentials; initialized a fresh synthetic data directory with disposable credentials and served OSS Observatory only on `127.0.0.1:19768`;
9. proved the synthetic PocketBase `/api/health` endpoint and the `items` collection API were available;
10. proved production CT127's config, running status and both service PID/state snapshots remained byte-identical throughout;
11. removed synthetic and restored data, backup credentials and source artifacts, gracefully shut down and destroyed CT9127, deleted only its recorded Tailscale device, revoked the exact auth-key ID, and independently proved the CTID, volume, device, ledger and local work artifacts absent.

## Confirmation handling

The token was generated after the adapter commit was pushed and applied on the first live attempt without failure.

## Successful approved attempt

Commit: `0ff4fb34806380b3d5d895b9727703ff98017422`

Confirmation:

```text
certify:cosmos:0ea60c2b4272a32a
```

Ledger:

```text
~/.local/state/infra/fleet-certification/history/2026-07-27T084802+0000-cosmos.json
```

All phases passed:

- `preflight`;
- `authkey`;
- `create`;
- `tailscale_join`;
- `bootstrap`;
- `source_deployed`;
- `build`;
- `restore_credentials_staged`;
- `restore`;
- `synthetic_runtime`;
- `health`;
- `production_immutable`;
- `shutdown`.

## Independent cleanup proof

After the successful run:

- the active ledger was absent and the successful ledger was archived with `status: CLEAN`;
- CTID 9127 was available cluster-wide;
- no `local-zfs` volume containing `subvol-9127-` existed;
- no Tailscale device named `cosmos-cert` existed;
- no Cosmos certification work artifact remained under the state directory;
- production CT127 remained running with unchanged Proxmox config digest `088f26d9ba0638b86a9d454463f235c00f9bea2e`;
- the captured production config files shared SHA-256 `4463910b55f940e248634336bdf260daff23554ef310c4209df90475b1e7de09` before and after;
- the captured production service state files shared SHA-256 `f715c2971425f13023a0d38ea11ac041d0b3105ee9a19b2df6e0070603968649` before and after.

No restored production session was started. No production restore, production write, Nix command, Notion mutation, Poppy Tailscale mutation or unrelated infrastructure mutation was performed.

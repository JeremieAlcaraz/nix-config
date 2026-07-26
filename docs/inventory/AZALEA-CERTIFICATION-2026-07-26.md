# Azalea reconstruction certification — 2026-07-26

Issue: #627

Result: **PASS**

Azalea is the first fleet row certified with a real, isolated Restic restore. It is also the first disposable application host created directly from a pinned OS template rather than cloned from a pre-authenticated template.

## Certified path

The adapter reconstructed Azalea without modifying production CT128:

1. proved CTID 9128 and hostname `azalea-cert` absent and captured production CT128's config/status baseline;
2. created a short-lived, single-use, ephemeral Tailscale auth key and downloaded the pinned Debian 12 template into Daisy's node-local cache when necessary;
3. created CT9128 from `local:vztmpl/debian-12-standard_12.12-1_amd64.tar.zst` through the provider's root-side `ct-up.sh` primitive;
4. joined the real tailnet and recorded the disposable device by stable API ID;
5. cloned `j12zcontent` at commit `ce7530ac3c7654550e00f8024b196bc0ade18908`, built KiwiFS as `j12zcontent-ce7530a`, and verified SHA-256 `b936f8acc33e15bf3d57a1ae29599e2a7279ddbfa6202e30ae4351ca784decc2` before guest deployment;
6. installed the complete disposable guest baseline (`restic`, rclone prerequisites, `rsync`) and staged read-only copies of production's Restic password and rclone configuration only inside the disposable guest;
7. listed the real production Restic repository and restored snapshot `5f4f0de5` into an isolated CT-local path;
8. proved 159 files were restored, then deployed `backup-source/serve-root` and the checksum-verified KiwiFS binary into the disposable guest;
9. proved the KiwiFS build tag and restored `index.md` health conditions;
10. proved production CT128's config and running status remained unchanged;
11. removed the isolated restore path, gracefully shut down and destroyed CT9128, deleted only the recorded Tailscale device, revoked the auth key, and removed local artifacts;
12. independently proved CTID 9128, `subvol-9128-*`, `azalea-cert`, the auth key, restore data, secret staging files and local work directories absent.

## Safe failed attempts and corrections

Six earlier approved attempts failed safely. Each ledger was archived `CLEAN` before the next attempt:

1. `certify:azalea:733c39b9c62cf888` (`ce750c96`) — the pinned Debian 12 template was absent from Daisy's local cache; the adapter now mirrors the canonical provisioner and downloads it from the official Proxmox catalog with checksum verification.
2. `certify:azalea:18c526ee44de2088` (`acbc59e4`) — Tailscale rejected `certify:azalea:<hash>` as an auth-key description because `:` is invalid; descriptions are now sanitized before API submission.
3. `certify:azalea:1ec18f24e502a21c` (`a00c9307`) — Daisy has no `just` binary in its non-interactive root PATH; the adapter now invokes the already-present provider root primitive directly.
4. `certify:azalea:180d88e9bd875b31` (`8799bb3b`) — `pct create` progress polluted stdout before the provider JSON. The adapter now extracts the final structurally valid status object and adopts preflight-proven CT/device identities before parsing. The one offline Tailscale device initially left by this failure was deleted by stable API ID before cleanup was accepted.
5. `certify:azalea:ad8b64691ac13031` (`2e37999a`) — the official rclone installer required an archive extractor missing from the minimal guest; `unzip` is now declared.
6. `certify:azalea:4716e8969dadda15` (`80bd7550`) — the real restore succeeded with 159 files, but deployment looked for live `serve-root` instead of the declared `backup-source/serve-root` layout and lacked `rsync`; both are now captured in the adapter and fixtures.

## Successful approved attempt

Commit: `f3a67638341ffb71b916e282c5c5bd00dbcb1787`

Confirmation: `certify:azalea:b883150ccdc3ff2e`

Ledger:

```text
~/.local/state/infra/fleet-certification/history/2026-07-26T114320+0000-azalea.json
```

All recorded phases passed:

- `preflight`;
- `authkey`;
- `create`;
- `tailscale_join`;
- `kiwifs_build`;
- `bootstrap`;
- `restore_credentials_staged`;
- `restore`;
- `health`;
- `production_immutable`;
- `shutdown`.

## Independent cleanup proof

After the successful run:

- the active ledger was absent;
- CTID 9128 was available cluster-wide;
- no `subvol-9128-*` volume existed on Daisy;
- no Tailscale peer named `azalea-cert` existed;
- the single-use auth key was revoked;
- production CT128 remained running with config digest `6e26ee0b97e4c74c41c1ae978818ae78d3649dd0`;
- the isolated restore, staged credential files, build checkout and every local artifact were removed;
- the cleanup gate archived the ledger with `status: CLEAN`.

No production restore, production write, Nix command, Notion mutation, Poppy Tailscale mutation or unrelated infrastructure mutation was performed.

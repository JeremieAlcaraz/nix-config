# Dahlia reconstruction certification — 2026-07-27

Issue: #627

Result: **PASS**

Dahlia is certified with a real isolated Restic restore, offline SQLite WAL validation, and a separate synthetic Imagia runtime. Restored production state and production Garage credentials were never loaded by the synthetic process.

## Declarative defect found and corrected

The first live attempt used the declared Debian 12 template. Its Node.js 18 package could install the lockfile but could not build Imagia: the pinned Vite, Tailwind and `better-sqlite3` dependency set requires Node.js 20. Production Dahlia already runs Debian 13 with Node.js `20.19.2`.

That attempt created CT9123 and joined Tailscale, then failed during `npm run build`. Cleanup removed the CT, volume, device, auth key and work artifacts; the ledger was independently archived `CLEAN` as:

```text
~/.local/state/infra/fleet-certification/history/2026-07-27T145133+0000-dahlia.json
```

The source contract was corrected at commit `874211bcde1e91409e515f0a08ec1778d51b666d` to use the exact Debian 13 template `debian-13-standard_13.6-1_amd64.tar.zst`, matching production and providing Node.js 20 without an external NodeSource bootstrap. A new plan-bound token was then generated.

## Certified path

1. validated running production Dahlia CT123 and captured its Proxmox config plus `imagia.service` PID/state;
2. created disposable Debian 13 CT9123, hostname `dahlia-cert`, on Daisy from the corrected exact OS template and `local-zfs`, with the declared 1 core, 1024 MB RAM and 16 GB disk;
3. joined the disposable CT to Tailscale with a short-lived single-use ephemeral key and recorded the device by stable API ID;
4. cloned Imagia at pinned commit `aa1d1f330a94e8b4d70c04f229c710fd5c393069`, installed the lockfile, passed TypeScript validation and built the frontend under Node.js 20;
5. read production Restic/rclone credentials once, staged them only inside CT9123, listed the real `rclone:gdrive_capsule:imagia` repository and restored snapshot `b163d7f1` into an isolated path;
6. validated the restored SQLite WAL set on a private copy so validation could replay/checkpoint without modifying restored evidence;
7. proved SQLite integrity and recovered 54 images, 40 references, 3 models and 2 comments;
8. never copied the production Imagia `.env` and never started the restored production database;
9. initialized a fresh synthetic `.local` directory, used only fixture Garage values, and started Imagia on `127.0.0.1:19766`;
10. proved `/api/health`, `/`, and `/api/images` responded successfully and the synthetic runtime remained linked only to its fresh state;
11. proved production CT123's config, running status and `imagia.service` PID/state remained byte-identical throughout;
12. removed synthetic and restored data, backup credentials and source artifacts, gracefully shut down and destroyed CT9123, deleted only its recorded Tailscale device, revoked the exact auth-key ID, and independently proved all cleanup categories empty.

## Successful approved attempt

Commit: `874211bcde1e91409e515f0a08ec1778d51b666d`

Confirmation:

```text
certify:dahlia:8fdd24087f76ce9a
```

Ledger:

```text
~/.local/state/infra/fleet-certification/history/2026-07-27T145812+0000-dahlia.json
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
- CTID 9123 was available cluster-wide;
- no `local-zfs` volume containing `subvol-9123-` existed;
- no Tailscale device named `dahlia-cert` existed;
- no Dahlia certification work artifact remained under the state directory;
- production CT123 remained running with unchanged Proxmox config digest `7d85d0e6dcb31cd6c6b7ee059a6215efc63371fd`;
- the captured production config files shared SHA-256 `90465e4289853b83697bfb7e21ffccfe5d19552134c9c036c1a744eadd511636` before and after;
- the captured production service state files shared SHA-256 `0356df32657942ac8a24765b1576a1568ee9465a175757b25ee61aabb5e706e4` before and after.

No production application secret was copied. No restored production session was started. No production restore, production write, Nix command, Notion mutation, Poppy Tailscale mutation or unrelated infrastructure mutation was performed.

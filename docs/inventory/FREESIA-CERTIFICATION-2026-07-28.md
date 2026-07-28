# Freesia reconstruction certification — 2026-07-28

Issue: #627

Result: **PASS**

Freesia is certified with a real isolated Restic restore, offline Homarr SQLite validation, and a separate synthetic Podman runtime using the exact pinned, digest-verified container image. Restored production appdata and the production `.env` were never loaded by the synthetic instance.

## Reconstruction defects found and corrected

Certification exposed two fail-closed issues. Both failed attempts cleaned CT9125, its volume, auth key and any test-owned Tailscale device before the next attempt; no production data was touched.

1. The declared OS template was Debian 12, but production Freesia already runs Debian 13. Podman's `overlay` graph driver is not supported over ZFS on the stock Debian 12 Podman build, so the pinned Homarr image failed to pull entirely. The inventory, runbook and adapter were corrected to the exact Debian 13 template already running in production.
2. After the restore succeeded, the synthetic Homarr container failed its health probe. Overriding `PORT` breaks Homarr's internal nginx-to-Next.js wiring and produces an infinite `/init` redirect loop; production also binds `HOSTNAME=0.0.0.0`, not `127.0.0.1`. The synthetic runtime was corrected to match the exact production port/hostname contract.

Clean failed ledgers:

```text
~/.local/state/infra/fleet-certification/history/2026-07-28T124551+0000-freesia.json
~/.local/state/infra/fleet-certification/history/2026-07-28T125208+0000-freesia.json
```

## Certified path

1. verified running production Freesia CT125 and captured its Proxmox config, `dashboard.service` PID/state, and running container image;
2. created disposable Debian 13 CT9125, hostname `freesia-cert`, on Daisy with the declared 1 core, 1024 MB RAM and 16 GB disk;
3. joined the disposable CT to Tailscale with a short-lived single-use ephemeral key and recorded the device by stable API ID;
4. installed Podman and pulled the exact pinned Homarr image `ghcr.io/homarr-labs/homarr:v1.70.0`, then verified the pulled image digest matched `sha256:ff8b6a48b8efb81f485a20142fb4952c1a983a85f4664b29403b103dfd2f5608`;
5. read production Restic/rclone credentials once, staged them only inside CT9125, listed the real `rclone:gdrive_capsule:dashboard` repository and restored snapshot `e7d89e57` into an isolated path;
6. validated the restored SQLite database offline: integrity check passed and the Homarr `user`, `app`, `board`, `integration` tables were present (1, 20, 1, 1 rows);
7. never copied production `.env` or `SECRET_ENCRYPTION_KEY` and never started the restored production database;
8. ran the verified digest-pinned image against fresh empty appdata and a disposable random `SECRET_ENCRYPTION_KEY`, bound with the same port/hostname contract as production;
9. proved the synthetic instance's `/api/health/live` and root login page responded successfully;
10. proved production CT125's config, running status, and `dashboard.service`/container image PID and state remained byte-identical throughout;
11. removed the synthetic container, restored data and staged credentials, gracefully shut down and destroyed CT9125, deleted only its recorded Tailscale device, revoked the exact auth-key ID, and independently proved all cleanup categories empty.

## Successful approved attempt

Commit: `fe6daf17697fb04ec40f1b44ffb9875d801bdb74`

Confirmation:

```text
certify:freesia:00b1da754d710fc4
```

Ledger:

```text
~/.local/state/infra/fleet-certification/history/2026-07-28T130820+0000-freesia.json
```

All phases passed:

- `preflight`;
- `authkey`;
- `create`;
- `tailscale_join`;
- `bootstrap`;
- `image_pulled`;
- `restore_credentials_staged`;
- `restore`;
- `synthetic_runtime`;
- `health`;
- `production_immutable`;
- `shutdown`.

## Independent cleanup proof

After the successful run:

- the active ledger was absent and the successful ledger was archived with `status: CLEAN`;
- CTID 9125 was available cluster-wide;
- no `local-zfs` volume containing `subvol-9125-` existed;
- no Tailscale device named `freesia-cert` existed;
- no Freesia certification work artifact remained;
- production CT125 remained running with unchanged Proxmox config digest `6652cbda7c6145dff778eb59fd920ee1ca6c6db8`;
- the captured production config files shared SHA-256 `2a583caaf57833c6a506be720e5eda312fa413ac2e8ead1269fcaabefa4fbf96` before and after;
- the captured production service/image state files shared SHA-256 `7866d851d483333663dcfa4bb5a4c909a998c1c9d5d782fefe84559923ec6c69` before and after.

No production `.env`, secret, or restored production session was loaded by any running process. No production restore, production write, Nix command, Notion mutation, Poppy Tailscale mutation or unrelated infrastructure mutation was performed.

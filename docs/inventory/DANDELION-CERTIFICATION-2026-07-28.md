# Dandelion reconstruction certification — 2026-07-28

Issue: #627

Result: **PASS**

Dandelion is certified from a rebuildable non-production NixOS recovery image, with a real isolated Restic restore, a full PostgreSQL smoke restore, and a Gitea staging runtime that cannot own canonical identity or external effects.

## Reconstruction defects found and corrected

Certification exposed four fail-closed issues. Every failed attempt cleaned CT9134, its volume, auth key, work files and any test-owned Tailscale device before the next attempt.

1. The first probe used bare `true`, which is absent from the minimal NixOS `pct exec` PATH. It was replaced with `/run/current-system/sw/bin/true`.
2. The pinned recovery tarball predated the declared LXC veth trigger and the root flake no longer exposed `nixosConfigurations.dandelion-stage`. The staging output was restored with `cutover = false`, the deterministic network trigger was added to certification, and the recovery image was rebuilt on Magnolia.
3. Backup credential reads used bare `cat` through `pct exec`; they now use `/run/current-system/sw/bin/cat`.
4. The restore validator was started without the NixOS system profile; it now runs through `bash -lc` so `find`, Restic and PostgreSQL tools resolve correctly.

Clean failed ledgers:

```text
~/.local/state/infra/fleet-certification/history/2026-07-28T073113+0000-dandelion.json
~/.local/state/infra/fleet-certification/history/2026-07-28T093220+0000-dandelion.json
~/.local/state/infra/fleet-certification/history/2026-07-28T095106+0000-dandelion.json
~/.local/state/infra/fleet-certification/history/2026-07-28T100249+0000-dandelion.json
```

No failed attempt reached a production restore or modified CT134.

## Recovery image proof

The root flake output `nixosConfigurations.dandelion-stage` was built on Magnolia at commit `564ffd9e`—never on Marigold.

Built artifact:

```text
size=433212976
sha256=95d353cafc97b9837a31fac50e21b3825963b74ff54df1dd9a589e22b629d4b9
```

The artifact was hash-verified and atomically installed as:

```text
/var/lib/vz/template/cache/nixos-dandelion-stage.tar.xz
```

## Certified path

1. verified the exact recovery tarball SHA-256 before creating any resource;
2. captured production CT134's Proxmox config and the PID/state of native Gitea and PostgreSQL;
3. created disposable unprivileged NixOS CT9134 on Daisy with 2 cores, 3072 MB RAM, 1024 MB swap and a 64 GB `local-zfs` rootfs;
4. booted the recovery image under its internal `dandelion-stage` safety identity and applied the deterministic LXC veth trigger;
5. joined Tailscale only as `dandelion-cert` using a short-lived single-use key recorded by stable API ID;
6. proved the staging safety marker, disabled production effects, active PostgreSQL/Gitea services, absence of `tailscale-serve-gitea`, and absence of `svc:gitea` publication;
7. proved the staging Gitea API served version `1.26.0` without using production state;
8. read production Restic/rclone inputs once and staged them only inside CT9134; the SOPS Age key and production Gitea secrets were never copied;
9. restored coherent snapshot `d04fd133` into `/var/tmp` without touching the staging runtime state;
10. validated 57,891 restored files and 138 bare Git repositories, and validated the PostgreSQL dump with `pg_restore --list`;
11. restored the dump into disposable database `dandelion_cert_f70d983e3b1e30e4`, proved 112 public tables, then dropped the database;
12. proved production CT134's config, running status and Gitea/PostgreSQL PID/state remained byte-identical;
13. removed restored data and staged credentials, gracefully shut down and destroyed CT9134, deleted only its recorded Tailscale device, revoked the exact auth-key ID, and independently proved all cleanup categories empty.

## Successful approved attempt

Commit: `8a7c5f56e51c0dca4d0d9c96cb483f3f6c9a39dc`

Confirmation:

```text
certify:dandelion:f70d983e3b1e30e4
```

Ledger:

```text
~/.local/state/infra/fleet-certification/history/2026-07-28T101415+0000-dandelion.json
```

All phases passed:

- `preflight`;
- `authkey`;
- `create`;
- `boot`;
- `network`;
- `tailscale_join`;
- `synthetic_runtime`;
- `health`;
- `restore_credentials_staged`;
- `restore`;
- `production_immutable`;
- `shutdown`.

## Independent cleanup and immutability proof

After the successful run:

- no active certification ledger remained;
- CTID 9134 was available cluster-wide;
- no `local-zfs` volume containing `subvol-9134-` existed;
- no Tailscale device named `dandelion-cert` existed;
- no Dandelion certification work artifact remained;
- production CT134 remained running with config digest `6cd823bccc7943d424b0758706a150233df31386`;
- production config evidence shared SHA-256 `f28b6fe0b3cfe8e752ea079a91820a6ac074541c9b84c1ee4183d8310a245fd2` before and after;
- production service evidence shared SHA-256 `edd765d3f13c7ab0a3cdef819ad3be05b9a59947aa35f258ac98f2255679ae06` before and after.

No Nix command ran on Marigold. No canonical Tailscale identity, SSH host key, SOPS Age key or `svc:gitea` route entered the disposable CT. No production restore, production write, Notion mutation, Poppy Tailscale mutation or unrelated infrastructure mutation was performed.

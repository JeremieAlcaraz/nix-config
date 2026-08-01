# Gardenia reconstruction certification — 2026-08-01

Issue: #627

Result: **PASS**

Gardenia is certified with a disposable Debian 13 CT, exact digest-pinned Twenty/PostgreSQL/Redis images, a real isolated Restic restore, PostgreSQL import validation and a separate fresh Twenty runtime with external integrations disabled. Production CT126 remained running and byte-identical throughout, even though its desired lifecycle remains stopped/onboot false.

## Declarative and bootstrap defects corrected

Certification exposed three fail-closed issues:

1. production runs Debian 13 while inventory declared Debian 12; the inventory and generated fleet index now reconstruct from the exact Debian 13 template;
2. Twenty stores its tables under `core` and workspace-specific schemas, not `public`; restore validation now counts all non-system schemas after import;
3. Debian 13 Podman/netavark does not install `aardvark-dns` automatically; without it, isolated container networks cannot resolve names. The disposable bootstrap now installs the DNS helper explicitly.

The two failed live attempts were independently cleaned before the next token:

```text
~/.local/state/infra/fleet-certification/history/2026-08-01T174550+0000-gardenia.json
~/.local/state/infra/fleet-certification/history/2026-08-01T175509+0000-gardenia.json
```

## Desired versus observed lifecycle

The declared target remains `expected_state: stopped` with `onboot: false`. At certification time CT126 and its Twenty stack had been running for approximately ten days. Certification treated this as observed runtime state, did not rewrite desired lifecycle intent, did not stop production and required the observed config/status/service/container identities to remain unchanged.

## Certified path

1. captured production CT126 Proxmox config, current running status, Twenty service/timer states and all four container identities;
2. created disposable CT9126 (`gardenia-cert`) from Debian 13 with the declared 2 cores, 4096 MB RAM, 1024 MB swap and 32 GB disk;
3. joined Tailscale with a short-lived single-use ephemeral key and recorded the test device by stable API ID;
4. installed Podman, netavark DNS support, Restic, rclone and PostgreSQL client tools;
5. pulled and digest-verified Twenty `v1.18.1`, PostgreSQL 16 and Redis 7-alpine against their declared immutable digests;
6. read production Restic/rclone credentials once, staged them mode `0600` only inside CT9126 and shredded local plaintext copies immediately after push;
7. restored real snapshot `f62ade88` from `rclone:gdrive_capsule:twenty` into an isolated path;
8. validated the manifest, 2,345,844-byte custom PostgreSQL dump, 226,257-byte schema, absence of env files and the declared local-storage directory;
9. imported the restored dump only into a disposable PostgreSQL container and validated 84 non-system tables; no restored Twenty server or worker was started;
10. removed the restore database, then created separate fresh PostgreSQL, Redis and storage volumes;
11. started only a fresh synthetic Twenty server with cron registration, Gmail and Calendar integrations disabled, fixture credentials, local storage and localhost-only publication;
12. proved the synthetic `/healthz` endpoint and all three synthetic containers healthy;
13. proved production CT126's config, running state, services and four production container identities remained byte-identical;
14. removed all synthetic and restore containers/networks/volumes, restored data and credentials, shut down and destroyed CT9126, deleted only the recorded Tailscale device, revoked the exact key and independently verified every cleanup category empty.

## Successful approved attempt

Commit:

```text
46d947bc3b40e53185dd60725fe7aa3b65c609f4
```

Confirmation:

```text
certify:gardenia:0c5dfd4bd59ea4ac
```

Ledger:

```text
~/.local/state/infra/fleet-certification/history/2026-08-01T180422+0000-gardenia.json
```

All phases passed:

- `preflight`;
- `authkey`;
- `create`;
- `tailscale_join`;
- `bootstrap`;
- `images_pulled`;
- `restore_credentials_staged`;
- `restore`;
- `synthetic_runtime`;
- `health`;
- `production_immutable`;
- `shutdown`.

## Independent cleanup and immutability proof

After the successful run:

- no active certification ledger existed;
- CTID 9126 was available cluster-wide;
- no `local-zfs` volume containing `subvol-9126-` existed;
- no Tailscale device named `gardenia-cert` existed;
- no Gardenia work directory or Daisy staging file remained;
- production CT126 remained running with unchanged config digest `0053c4a664c25d6967c6766b37da2f4c66389ee7`;
- production config captures shared SHA-256 `7476c2fa5fa028fd3b4c080d03c2753ab4c819148938baf4ca70b3be50935fa4` before and after;
- production runtime captures shared SHA-256 `891956881b417b77e66b5e7372653a6be9423ab296a4d3f654c371b490cb2cf7` before and after.

No production restore, restored production application/worker runtime, production write, lifecycle mutation, Nix command, Notion mutation, Poppy Tailscale mutation or unrelated infrastructure mutation was performed.

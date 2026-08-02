# Hyacinth reconstruction certification — 2026-08-02 (recertified)

Issue: #627 (backup migration: #673)

Result: **PASS**

This supersedes the earlier same-day certification. Between the two runs, #673 replaced Hyacinth's stale Marigold-pull backup mechanism (no real snapshot since 2026-06-26) with a native Restic job running on CT113 itself, matching every other certified workload. This certification validates the new native mechanism end-to-end.

Hyacinth is certified from the stopped Crocus Seedling template with a linked clone, a checksum-verified pinned `hermes-agent` source checkout, a real isolated Restic restore of the **native** production Hermes runtime snapshot, and read-only `hermes doctor` runtime proof against the restored `state.db`. The restored production Hermes runtime — including real Telegram/Matrix/Clover credentials and channel state — was never used to start a real gateway process. Production CT113 remained running and byte-identical throughout.

## Backup mechanism migration (#673)

Before this certification, `hosts/hyacinth/scripts/backup-state.sh` pulled runtime state from the CT and ran `restic backup` from Marigold using Marigold-local credentials. That mechanism silently stopped producing snapshots after 2026-05-28. It has been replaced by a native job on CT113:

- source: `hosts/hyacinth/services/hermes-gateway/backup/`;
- repository: `rclone:gdrive_crocus:hyacinth-hermes-runtime` (previously `rclone:gdrive_backup:hermes-hyacinth-runtime`);
- consistency: SQLite online-backup copies of `state.db`, `kanban.db`, `verification_evidence.db` and `response_store.db`, with no gateway pause;
- validated in production before this certification: `setup-backup.sh apply hyacinth`, a real manual first backup (254 files, 49.9 MiB, snapshot `7d8922af`), `restic check --read-data-subset=100%` with no errors, and `restore-smoke.sh apply hyacinth` confirming all four databases intact;
- timer enabled and active, next run `2026-08-03 03:17:58 UTC`.

## Certified path

1. verified stopped Seedling template CT106 and captured its full source configuration;
2. captured production Hyacinth CT113 config, running status and `hermes-gateway.service`/process identity;
3. created linked clone CT9113, hostname `hyacinth-cert`, without a storage override, `onboot=0`, `protection=0`;
4. verified a genuine Tailscale online join and recorded the test device by stable API ID;
5. shallow-fetched `hermes-agent` at pinned commit `46d029a801a39df4eb139778d11d8ecfb4d80854` and checksum-verified `hermes_cli/main.py` and `pyproject.toml`;
6. synced the pinned, Git-metadata-stripped source into the disposable clone and installed a fresh Python venv with `pip install -e .[cron,cli]`, then proved `hermes_cli.main` imports;
7. read production CT113's own `rclone.conf` and dedicated Restic password once, staged both mode `0600` only inside CT9113 and shredded local plaintext immediately after push — the same native credential source the real backup job now uses;
8. listed and restored the real `rclone:gdrive_crocus:hyacinth-hermes-runtime` snapshot `7d8922af` into an isolated path;
9. validated the restored `state.db` integrity (`ok`), `memories/USER.md`, `sessions/sessions.json`, `auth.json` and `.env`/`config.yaml` presence offline, without starting any Hermes process;
10. copied only the restored `state.db`/`config.yaml` into a fresh, isolated `HERMES_HOME` and ran the read-only `hermes doctor` diagnostic — no gateway, no Telegram/Matrix/Clover network calls;
11. independently re-verified `state.db` integrity and proved no real gateway process was running on the disposable clone;
12. proved production CT113's config, running state and gateway identity remained byte-identical, and proved the Seedling source template remained stopped and unchanged;
13. removed the restored state, credentials and disposable venv, gracefully shut down and destroyed CT9113, deleted only the recorded Tailscale device, and independently verified every cleanup category empty.

## Successful approved attempt

Commit:

```text
410d94c1525c0991cc989c5b2258693b26febf6a
```

Hermes-agent source commit:

```text
46d029a801a39df4eb139778d11d8ecfb4d80854
```

Confirmation:

```text
certify:hyacinth:dfee87a17ef0428b
```

Ledger:

```text
~/.local/state/infra/fleet-certification/history/2026-08-02T155532+0000-hyacinth.json
```

All phases passed:

- `preflight`;
- `clone`;
- `start`;
- `boot`;
- `tailscale_join`;
- `bootstrap`;
- `source_install`;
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
- CTID 9113 was available cluster-wide;
- no `local-zfs` volume containing `subvol-9113-` existed;
- no Tailscale device named `hyacinth-cert` existed;
- no Hyacinth work directory or Crocus staging file remained;
- production CT113 remained running with the same PID (`643522`) and unchanged config digest `3cccfe43996d027147f996ce8d2dc7f5da547254`;
- production config captures shared SHA-256 `2af9e20b7b4811ac6aab92c925d6874ac5654c6a732bfb3be0962dab7f91946c` before and after;
- production runtime captures shared SHA-256 `3f2e2624f84a88c6a65cdaa46882211a6c5f87954e7c24db82ed5311f996dcdd` before and after;
- Seedling CT106 remained stopped and unchanged.

No production restore, real gateway process, Telegram/Matrix/Clover network call, production write, Nix command, Notion mutation, Poppy Tailscale mutation or unrelated infrastructure mutation was performed.

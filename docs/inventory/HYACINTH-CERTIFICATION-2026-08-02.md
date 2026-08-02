# Hyacinth reconstruction certification — 2026-08-02

Issue: #627

Result: **PASS**

Hyacinth is certified from the stopped Crocus Seedling template with a linked clone, a checksum-verified pinned `hermes-agent` source checkout, a real isolated Restic restore of the production Hermes runtime snapshot, and read-only `hermes doctor` runtime proof against the restored `state.db`. The restored production Hermes runtime — including real Telegram/Matrix/Clover credentials and channel state — was never used to start a real gateway process. Production CT113 remained running and byte-identical throughout the successful attempt.

## Defects found and corrected

Two live attempts failed closed before reaching a false positive:

1. the adapter assumed production CT113 has a local `rclone.conf`/Restic password like every other certified workload; in reality Hyacinth's real backup job (`hosts/hyacinth/scripts/backup-state.sh`) runs from Marigold itself. The adapter now sources credentials from Marigold's own local rclone configuration and the documented local Restic password file, matching the real backup job's credential source exactly;
2. the health check's `pgrep -f "hermes_cli.main gateway"` matched the invoking `sh -lc` shell's own argv text (which contains that literal string), always reporting a false "gateway running" positive even with no real gateway process. The check now excludes the invoking shell's own PID before treating any match as a real process.

Both fixes were committed and pushed before the fresh token that produced the successful attempt. The two failed live ledgers were independently cleaned before each retry:

```text
~/.local/state/infra/fleet-certification/history/2026-08-02T081100+0000-hyacinth.json
~/.local/state/infra/fleet-certification/history/2026-08-02T081955+0000-hyacinth.json
```

## Certified path

1. verified stopped Seedling template CT106 and captured its full source configuration;
2. captured production Hyacinth CT113 config, running status and `hermes-gateway.service`/process identity;
3. created linked clone CT9113, hostname `hyacinth-cert`, without a storage override, `onboot=0`, `protection=0`;
4. verified a genuine Tailscale online join and recorded the test device by stable API ID;
5. shallow-fetched `hermes-agent` at pinned commit `46d029a801a39df4eb139778d11d8ecfb4d80854` and checksum-verified `hermes_cli/main.py` and `pyproject.toml`;
6. synced the pinned, Git-metadata-stripped source into the disposable clone and installed a fresh Python venv with `pip install -e .[cron,cli]`, then proved `hermes_cli.main` imports;
7. read Marigold's local rclone configuration and local Restic password once, staged both mode `0600` only inside CT9113 and shredded local plaintext immediately after push;
8. listed and restored the real `rclone:gdrive_backup:hermes-hyacinth-runtime` snapshot `3cad978c` into an isolated path;
9. validated the restored `state.db` integrity (`ok`), `memories/USER.md`, `sessions/sessions.json`, `auth.json` and `.env`/`config.yaml` presence offline, without starting any Hermes process;
10. copied only the restored `state.db`/`config.yaml` into a fresh, isolated `HERMES_HOME` and ran the read-only `hermes doctor` diagnostic — no gateway, no Telegram/Matrix/Clover network calls;
11. independently re-verified `state.db` integrity and proved no real gateway process was running on the disposable clone;
12. proved production CT113's config, running state and gateway identity remained byte-identical, and proved the Seedling source template remained stopped and unchanged;
13. removed the restored state, credentials and disposable venv, gracefully shut down and destroyed CT9113, deleted only the recorded Tailscale device, and independently verified every cleanup category empty.

## Successful approved attempt

Commit:

```text
f6fbd8f0ab6b91f419eb7948ceb684d0165c04f4
```

Hermes-agent source commit:

```text
46d029a801a39df4eb139778d11d8ecfb4d80854
```

Confirmation:

```text
certify:hyacinth:f50c2f7ae29be3ab
```

Ledger:

```text
~/.local/state/infra/fleet-certification/history/2026-08-02T082720+0000-hyacinth.json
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

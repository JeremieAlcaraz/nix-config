# content-dev-sync

Infra-owned Mutagen mirror from the authoritative Marigold checkout to Bluebell:

```text
~/code/j12zcontent
  -> root@bluebell:/srv/j12zcontent/repo
```

## Contract

- session: `j12z-content-bluebell`;
- mode: `one-way-replica`;
- controller: Marigold;
- source of truth: Marigold + Git;
- beta: disposable Bluebell runtime mirror;
- auto-start: `com.j12z.content-dev-sync` LaunchAgent;
- retry: every 60 seconds, while Mutagen itself handles reconnects;
- installation: pinned Mutagen 0.18.1 official Darwin arm64 release with SHA-256 verification;
- global `~/.mutagen.yml` is ignored deliberately.

The controller uses OpenSSH because Mutagen's official SSH transport invokes `ssh` and `scp`. Dedicated wrappers enforce `StrictHostKeyChecking=yes` against a mode-`0600` `known_hosts` generated atomically from Bluebell's `sshHostKeys` advertised by the local Tailscale control plane. Bluebell is reached by its full MagicDNS identity; there is no trust-on-first-use, public route or VIP.

`MUTAGEN_DATA_DIRECTORY` points to `~/.local/state/content-dev-sync/mutagen`, isolating this daemon and its sessions from the existing dotfiles-owned Acacia daemon.

Mutagen 0.18.1 can receive its transient remote agent through Tailscale SFTP without the executable bit. Immediately before first session creation, the controller starts a bounded 20-second guard that applies mode `0700` only to root's `.mutagen-agent*` temporary files. It does not run during normal resume/reconnect and never touches mirror content.

## Commands

From the infra repository:

```bash
just content-dev-sync-apply          # dry-run
just content-dev-sync-start
just content-dev-sync-status
just content-dev-sync-monitor
just content-dev-sync-flush
just content-dev-sync-pause
just content-dev-sync-resume
just content-dev-sync-smoke
just content-dev-sync-check
just content-dev-sync-stop
```

`stop` pauses but preserves the session. `terminate` and `reset` exist only on the controller and are intentionally not normal `just` recipes because recreating a `one-way-replica` can delete beta-only content.

## Exclusions

The session ignores VCS metadata plus local dependencies, Python environments, build output, caches, logs, `.kiwi/state`, `.env*`, `_secrets` and `secrets` directories. Ignored beta paths are retained, allowing #723 to keep `node_modules` and build caches on Bluebell.

Mutagen locks ignores into a session when it is created. After changing the ignore contract, review the destructive impact and explicitly reset the session.

## Safety

The ignored `.CONTENT_DEV_MUTAGEN_MIRROR` marker is installed as root-owned mode `0444` on Bluebell. SSH host-key rotation is accepted only after the new key appears in the authenticated Tailscale status response; raw key scanning and `StrictHostKeyChecking=no` are forbidden. The smoke test uses a unique temporary directory and verifies:

1. create, update and delete propagation;
2. excluded paths never reach beta;
3. an unauthorized beta modification is overwritten while alpha remains unchanged.

No secret is required by this workload. No backup is required because the mirror and Mutagen state are reconstructible.

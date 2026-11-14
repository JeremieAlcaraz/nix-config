# Miroir de code Mutagen de J12Z Content sur Bluebell

> **Historical pre-#800 contract.** The active mirror now uses
> `hosts/marigold/services/content-sync/mimicontent-live-mirror.json` and
> `~/code/mimicontent`. The J12Z profile is retained under
> `hosts/marigold/services/content-sync/legacy/content-dev-sync/` as offline
> recovery evidence and must not be resumed through normal recipes.

The historical infra-owned Bluebell mirror transported runtime code only:

```text
Marigold ~/code/j12zcontent
  -> root@bluebell:/srv/j12zcontent/repo
       /content ignored
```

The durable editorial checkout is independent at `/var/lib/content/repo` and is never a Mutagen endpoint.

## Safety model

The session uses Mutagen `one-way-replica`. Beta additions are deleted and Beta modifications are overwritten, except for ignored paths. Mutagen’s official ignore contract states that an ignored path is not scanned, propagated or deleted. The root-relative `/content` ignore therefore preserves the old Beta content as rollback while preventing future editorial propagation.

Ignore configuration is locked when a session is created. The code-only contract consequently uses a new session and state directory instead of modifying, resetting or terminating the existing session.

## Historical declaration

- profile: `hosts/marigold/services/content-sync/live-mirror.json`;
- session: `j12z-content-code-bluebell`;
- state: `~/.local/state/live-mirror/content-code-sync`;
- LaunchAgent: `com.j12z.content-code-sync`;
- mode: `one-way-replica`;
- code destination: `/srv/j12zcontent/repo`;
- durable data: `/var/lib/content/repo/content` (outside this mirror).

The profile combines `/content` with the shared exclusions for VCS metadata, dependencies, environments, build output, caches, logs and secrets. It passes `--no-global-configuration` and uses dedicated Mutagen and known-hosts state.

## Migration and rollback

The historical declarations remain tracked as
`hosts/marigold/services/content-sync/legacy-live-mirror.json` and under
`hosts/marigold/services/content-sync/legacy/content-dev-sync/`.

`just content-sync-migrate` remains a fail-closed historical planner. Its apply
and rollback modes are retired by #800. Recovery must follow
`hosts/marigold/services/content-sync/RECONCILIATION-800.md`; it never resumes an
old writer implicitly and never invokes `terminate` or `reset`.

## Operations

```bash
just content-sync-status
just content-sync-monitor
just content-sync-flush
just content-sync-pause
just content-sync-resume
just content-sync-check
just content-sync-stop
```

The LaunchAgent retries every 60 seconds. The dedicated SSH wrapper keeps strict host-key verification using keys obtained from authenticated local Tailscale status. No Tailscale configuration is mutated by this workflow.

## References

- [Mutagen ignores](https://mutagen.io/documentation/synchronization/ignores/)
- [Mutagen synchronization](https://mutagen.io/documentation/synchronization/)
- [Git bundle](https://git-scm.com/docs/git-bundle)

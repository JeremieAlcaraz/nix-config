# J12Z Content → Bluebell Mutagen code mirror

The infra-owned Bluebell mirror transports runtime code only:

```text
Marigold ~/code/j12zcontent
  -> root@bluebell:/srv/j12zcontent/repo
       /content ignored
```

The durable editorial checkout is independent at `/var/lib/content/repo` and is never a Mutagen endpoint.

## Safety model

The session uses Mutagen `one-way-replica`. Beta additions are deleted and Beta modifications are overwritten, except for ignored paths. Mutagen’s official ignore contract states that an ignored path is not scanned, propagated or deleted. The root-relative `/content` ignore therefore preserves the old Beta content as rollback while preventing future editorial propagation.

Ignore configuration is locked when a session is created. The code-only contract consequently uses a new session and state directory instead of modifying, resetting or terminating the existing session.

## Active declaration

- profile: `hosts/marigold/services/content-sync/live-mirror.json`;
- session: `j12z-content-code-bluebell`;
- state: `~/.local/state/live-mirror/content-code-sync`;
- LaunchAgent: `com.j12z.content-code-sync`;
- mode: `one-way-replica`;
- code destination: `/srv/j12zcontent/repo`;
- durable data: `/var/lib/content/repo/content` (outside this mirror).

The profile combines `/content` with the shared exclusions for VCS metadata, dependencies, environments, build output, caches, logs and secrets. It passes `--no-global-configuration` and uses dedicated Mutagen and known-hosts state.

## Migration and rollback

The historical declaration remains tracked as `hosts/marigold/services/content-sync/legacy-live-mirror.json`.

```bash
just content-sync-migrate
# explicit approval boundary
just content-sync-migrate apply content-code-only
```

The migration pauses and preserves `j12z-content-bluebell`, creates `j12z-content-code-bluebell`, and validates the new session. It never invokes `terminate` or `reset`.

```bash
just content-sync-migrate rollback restore-legacy
```

Rollback pauses the code-only session and resumes the preserved historical profile. No session state or Beta content is deleted.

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

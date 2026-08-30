# J12Z Content → Bluebell Mutagen mirror

This is the infra-owned development mirror introduced by infra #722 and the canary selected by infra #748 for the shared `live-mirror` controller.

```text
Marigold ~/code/j12zcontent (Alpha, authoritative)
  -> root@bluebell:/srv/j12zcontent/repo (Beta, disposable)
```

## Safety model

The session uses Mutagen `one-way-replica`. Per the official synchronization documentation, Beta is an exact replica: Beta additions are deleted and Beta modifications are overwritten. No conflict can occur in this mode. Never edit Bluebell's mirror.

The session ignores VCS metadata, dependencies, environments, build output, caches, `.kiwi/state`, logs and secrets. Mutagen locks ignores into the session at creation, so changing the ignore contract requires an explicitly reviewed reset.

An ignored, root-owned mode `0444` marker at `/srv/j12zcontent/repo/.CONTENT_DEV_MUTAGEN_MIRROR` records the destructive contract without being removed by replication.

## Ownership

- Git and edits: Marigold;
- Mutagen daemon and LaunchAgent: Marigold;
- runtime mirror: Bluebell;
- Air/Vite consumers: infra #723;
- production releases: independent main-based workflows to Azalea.

This session does not reuse the dotfiles `j12z-sync` command or the `j12z-acacia` session.

## Migration canari #748

Le profil cible est `hosts/marigold/services/content-dev-sync/live-mirror.json`. Les validations repository-only sont :

```bash
cd ~/infra
just live-mirror-validate hosts/marigold/services/content-dev-sync/live-mirror.json
just live-mirror-apply hosts/marigold/services/content-dev-sync/live-mirror.json
just live-mirror-launchd hosts/marigold/services/content-dev-sync/live-mirror.json
```

Ces commandes restent en dry-run et ne touchent ni Mutagen, ni launchd, ni Bluebell. Le contrôleur historique reste actif jusqu’à une bascule séparément approuvée.

La session historique ne possède pas toutes les exclusions obligatoires du moteur partagé et Mutagen 0.18.1 ne permet pas de l’éditer. La migration utilise donc `replace` :

- arrêter l’ancien LaunchAgent pour empêcher toute reprise concurrente ;
- pauser sa session dans `~/.local/state/content-dev-sync` sans la terminer ;
- créer la session de même nom dans `~/.local/state/live-mirror/content-dev-sync` ;
- conserver intégralement l’ancien état et le contrôleur pour rollback.

Voir `docs/live-mirrors/MIGRATION.md` avant toute commande runtime.

## Rebuild historique avant bascule

```bash
cd ~/infra
just content-dev-sync-apply
# review + explicit runtime approval
just content-dev-sync-apply apply
just content-dev-sync-smoke
```

The pinned official Mutagen archive contains both the Darwin arm64 CLI and the remote agent bundle. The controller deliberately passes `--no-global-configuration` and uses a dedicated `MUTAGEN_DATA_DIRECTORY`, making the daemon and session independent from `~/.mutagen.yml` and the Acacia daemon.

Mutagen's SSH transport is wrapped with `StrictHostKeyChecking=yes`. A dedicated `known_hosts` is regenerated atomically from Bluebell's `sshHostKeys` in the authenticated local Tailscale status response. Trust-on-first-use, `ssh-keyscan` and disabled host-key checking are forbidden.

Tailscale SFTP can copy Mutagen 0.18.1's transient remote agent without its executable bit. First session creation therefore starts a bounded 20-second `0700` guard scoped only to root's `.mutagen-agent*` temporary files; normal reconnects do not use it.

## Operations

```bash
just content-dev-sync-status
just content-dev-sync-monitor
just content-dev-sync-flush
just content-dev-sync-pause
just content-dev-sync-resume
just content-dev-sync-check
just content-dev-sync-stop
```

The LaunchAgent starts at login and retries every 60 seconds. Once the session exists, the Mutagen daemon handles endpoint reconnection.

## References

- [Mutagen file synchronization](https://mutagen.io/documentation/synchronization/)
- [Mutagen ignores](https://mutagen.io/documentation/synchronization/ignores/)
- [Mutagen SSH transport](https://mutagen.io/documentation/transports/ssh/)
- [Mutagen installation](https://mutagen.io/documentation/introduction/installation/)

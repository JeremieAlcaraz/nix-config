Hote macOS gere par nix-darwin, Homebrew et preferences systeme. Sert de poste principal avec outils de dev, fonts, et automatisations locales.

## Backup marigold essentials

Le backup local Restic/launchd de marigold est documenté dans [`../../docs/backups/MARIGOLD-ESSENTIALS.md`](../../docs/backups/MARIGOLD-ESSENTIALS.md).

Implémentation : `hosts/marigold/backups/marigold-essentials/`.

## J12Z Content development mirror

Le workload [`services/content-dev-sync/`](./services/content-dev-sync/) pilote depuis Marigold le miroir Mutagen unidirectionnel vers Bluebell. Son binaire Mutagen checksum-pinné, son LaunchAgent, ses commandes et ses tests appartiennent à `infra` et ne dépendent pas fonctionnellement des dotfiles.

```bash
just content-dev-sync-status
just content-dev-sync-monitor
just content-dev-sync-smoke
```

Le checkout `~/code/j12zcontent` reste l’unique source de travail. Bluebell est une réplique runtime destructible ; Acacia et Azalea ne font pas partie de cette session.

## Mimibook live mirror

Le workload [`services/mimibook-sync/`](./services/mimibook-sync/) pilote une seconde session Mutagen entièrement isolée vers Buttercup. `~/code/mimibook` reste l’unique checkout Git ; `/srv/mimibook/repo` est un miroir runtime reconstructible qui conserve ses dépendances, caches et sorties générées exclues.

```bash
just mimibook-sync-status
just mimibook-sync-monitor
just mimibook-sync-smoke
```

Cette session utilise son propre binaire épinglé, état Mutagen, `known_hosts`, LaunchAgent et logs. Elle ne committe et ne pousse jamais Git.

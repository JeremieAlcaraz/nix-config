Hote macOS gere par nix-darwin, Homebrew et preferences systeme. Sert de poste principal avec outils de dev, fonts, et automatisations locales.

## CLI MimiDoc

Home Manager installe `mimidoc` depuis le [paquet Nix](../../nix/packages/mimidoc.nix), qui épingle le tarball de la release Gitea et son empreinte. La commande ne dépend ni d’un checkout de développement, ni d’un alias shell. Le wrapper utilise Node 22 et définit `MIMIDOC_URL` par défaut à `https://host.tailnet.example` ; une variable explicite permet de choisir une instance de recette.

Après activation, lancer ces deux commandes **depuis un appel shell de Pi**, et non seulement dans un terminal interactif :

```bash
command -v mimidoc
mimidoc --help
```

Cette recette n’écrit rien sur Lily. La génération n’est possible qu’après livraison de `POST /api/documents/generate` sur Lily ; ne pas utiliser la galerie de production comme test d’installation.

Pour un futur conteneur agent géré par Nix, réutiliser le même fichier avec `pkgs.callPackage` (adapter le chemin d’import) dans le profil qui exécute l’agent. Vérifier l’accès Tailscale au service Documents dans ce contexte et la résolution du binaire par l’agent. Aucun conteneur n’est modifié par la déclaration Marigold.

## Crocus Proxmox auto-login

Extension Chromium locale qui lance la connexion Tailscale (realm `tailscale`) sur l'interface Proxmox de Crocus sans clic : [`browser/crocus-autologin/`](./browser/crocus-autologin/README.md) (infra#914). Chargée en mode développeur, désactivable avec `?manuel`.

## Backup marigold essentials

Le backup local Restic/launchd de marigold est documenté dans [`../../docs/reference/marigold-essentials-backup.md`](../../docs/reference/marigold-essentials-backup.md).

Implémentation : `hosts/marigold/backups/marigold-essentials/`.

Les tâches de fond regroupées dans Todoux et la préparation de l’app de sauvegarde indépendante sont documentées dans [`services/todoux/README.md`](services/todoux/README.md).

## MimiContent development mirror

Le workload [`services/content-sync/`](./services/content-sync/) pilote depuis Marigold le miroir Mutagen unidirectionnel canonique vers Bluebell avec le moteur partagé `ops/mutagen/live-mirror/`. La source autoritative est `~/code/mimicontent`; Bluebell reste une réplique runtime reconstructible.

```bash
just content-sync-status
just content-sync-monitor
just content-sync-check
```

Les anciens profils J12Z sont pausés et conservés uniquement sous `services/content-sync/legacy/` comme preuve de récupération. Ils ne constituent pas un second workload et ne doivent pas être repris en parallèle du profil canonique.

## MimiRelation live mirror

Le workload [`services/mimirelation-sync/`](./services/mimirelation-sync/) déclare le miroir `one-way-replica` de `~/code/mimirelation` vers Jasmine. Il utilise le moteur partagé avec un state directory, des logs, un `known_hosts` et un LaunchAgent propres au profil.

```bash
just mimirelation-sync-apply       # dry-run
just mimirelation-sync-status
just mimirelation-sync-smoke
```

`/srv/mimirelation/repo` reste reconstructible. Les données PocketBase sous `/var/lib/mimirelation/pb_data`, le runtime Process Compose et la publication Tailscale sont hors du miroir et traités par des stories séparées.

## Mimibook live mirror

Le workload [`services/mimibook-sync/`](./services/mimibook-sync/) pilote une seconde session Mutagen entièrement isolée vers Buttercup. `~/code/mimibook` reste l’unique checkout Git ; `/srv/mimibook/repo` est un miroir runtime reconstructible qui conserve ses dépendances, caches et sorties générées exclues.

```bash
just mimibook-sync-status
just mimibook-sync-monitor
just mimibook-sync-smoke
```

Cette session utilise son propre binaire épinglé, état Mutagen, `known_hosts`, LaunchAgent et logs. Elle ne committe et ne pousse jamais Git.

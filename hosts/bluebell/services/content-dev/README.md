# content-dev

## Rôle

Maintenir sur Bluebell le développement live de `~/code/j12zcontent/apps/kiwifs` contre le seul répertoire canonique `~/code/j12zcontent/content`.

Marigold reste l’unique checkout Git et la source autoritative. Mutagen fournit une réplique `one-way-replica` destructible sous `/srv/j12zcontent/repo`; systemd lance Process Compose, qui supervise Air pour Go et Vite pour le HMR navigateur.

## Runtime

- host : `bluebell` ;
- utilisateur non privilégié : `contentdev` ;
- unité : `content-dev.service` ;
- backend : `127.0.0.1:3333`, non accessible depuis le réseau ;
- UI/proxy API : `https://host.tailnet.example`, service Tailscale privé `svc:dev-content` ;
- profil partagé : `/srv/j12zcontent/repo/apps/kiwifs/process-compose.j12z.yaml` ;
- état dérivé : `/var/lib/content-dev` ;
- caches Go/npm/Vite : `/var/cache/content-dev` et les `node_modules` distants.

Le serveur Process Compose est désactivé. Le backend et Vite restent loopback-only ; `svc:dev-content` termine HTTPS et relaie vers `127.0.0.1:5174`. L’allowlist Vite accepte uniquement le FQDN du service, et Vite relaie `/api`, `/raw` et `/health` vers le backend.

Les versions et checksums sont centralisés dans [`runtime-versions.env`](./runtime-versions.env). [`bootstrap.sh`](./bootstrap.sh) installe les distributions officielles épinglées. [`apply-runtime.sh`](./apply-runtime.sh) exige le marqueur Mutagen, converge les dépendances distantes, restaure l’archive vendored `ui-dist.tar.gz` pour satisfaire le `go:embed` sans build Vite de production gourmand en mémoire, valide systemd et Process Compose, puis active l’unité. Le serveur Vite reste source-based et conserve le HMR.

La convergence npm est indexée par le SHA-256 de `package-lock.json` sous `/var/lib/content-dev/npm-lock.sha256`; un apply identique conserve `node_modules` et les caches d’optimisation Vite. Les builds Go utilisent `GOFLAGS=-p=1` et un prébuild séquentiel. Le heap Node/Vite est borné à 768 Mio. Ces limites empêchent les phases de warm-up de saturer les 2 Gio du CT.

## Frontière des stories

- infra #721 : LXC et prérequis ;
- infra #722 : miroir Mutagen automatique Marigold → Bluebell ;
- infra #723 : systemd, Process Compose, Air, Vite, checks et récupération ;
- j12zcontent #136 : profil applicatif portable local/distant.

## Exploitation

Depuis `~/code/infra` :

```bash
just content-dev-runtime-status
just content-dev-runtime-logs
just content-dev-runtime-check
just content-dev-runtime-smoke
just content-dev-runtime-restart
```

Le smoke provoque volontairement trois pannes bornées : Vite, backend Go et processus principal Process Compose. Il exige leur reprise automatique avant de réussir.

## Pannes et récupération

1. **Mutagen indisponible** : le runtime continue sur le dernier miroir convergé. Réparer puis exécuter `just content-dev-sync-resume`, `just content-dev-sync-flush` et le check runtime.
2. **Erreur Go** : Air conserve l’erreur dans journald et reconstruit au changement suivant. Corriger sur Marigold uniquement.
3. **Erreur Vite** : Process Compose redémarre Vite avec backoff ; inspecter `just content-dev-runtime-logs`.
4. **Process Compose arrêté** : systemd redémarre l’unité après cinq secondes.
5. **Miroir à reconstruire** : arrêter le runtime, arrêter la session Mutagen, supprimer uniquement `/srv/j12zcontent/repo` après approbation explicite, recréer la session #722, puis rejouer `just host-apply bluebell apply`.

## Secrets et sauvegarde

Aucun secret durable n’est requis. `.env*`, `secrets`, `.git`, dépendances et caches sont exclus de Mutagen. Le marqueur root-owned mode `0444` rappelle que la Beta n’est ni un checkout ni une surface d’édition.

Le miroir, les caches et l’état sont reconstructibles et non sauvegardés. Acacia, Azalea, les dotfiles et la production sont hors de cette déclaration.

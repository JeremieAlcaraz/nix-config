# content

## Rôle

Exécuter KiwiFS sur Bluebell avec deux autorités physiquement séparées :

- code live et HMR : `/srv/j12zcontent/repo/apps/kiwifs`, répliqué par Mutagen ;
- contenu durable : `/var/lib/content/repo/content`, checkout Git hors Mutagen.

Le runtime systemd lance Process Compose, qui supervise Air pour Go et Vite pour le navigateur. Git/Gitea reste l’autorité durable du contenu.

## Runtime

- utilisateur : `contentdev` ;
- unité : `content.service` ;
- backend : `127.0.0.1:3333` ;
- UI : `127.0.0.1:5174`, publiée uniquement par `svc:content` ;
- code : `/srv/j12zcontent/repo/apps/kiwifs` ;
- contenu : `/var/lib/content/repo/content` ;
- état dérivé : `/var/lib/content/runtime` ;
- caches : `/var/cache/content`.

Le serveur Process Compose est désactivé. Backend et Vite restent loopback-only ; aucun Funnel n’est autorisé.

## Contrat #761

[`git-workspace.sh`](./git-workspace.sh) initialise ou vérifie le checkout durable à partir d’un bundle de `main`, sans credential réseau. Il refuse :

- un workspace existant sale ou inattendu ;
- une branche autre que `main` ;
- un remote différent de l’URL Gitea sans secret ;
- un dépôt `content/.git` imbriqué ;
- un chemin stagé hors `content/**`.

[`content.service`](./content.service) conserve simultanément l’ancienne copie Mutagen et le nouveau workspace en lecture seule. `KIWIFS_VERSIONING=none` reste obligatoire jusqu’au cutover #763. Seuls l’état et le verrou KiwiFS sont bind-mountés depuis `/var/lib/content/runtime`.

[`apply-runtime.sh`](./apply-runtime.sh) exige le marqueur Mutagen, le marqueur Git et un checkout propre avant de converger les dépendances et redémarrer le runtime. Il ne crée jamais le workspace et ne recrée jamais Mutagen implicitement.

## Dépendances et performances

Les versions et checksums vivent dans [`runtime-versions.env`](./runtime-versions.env). Le build Go est séquentiel avec `GOFLAGS=-p=1`. La convergence npm est indexée par le SHA-256 de `package-lock.json`; le heap Node/Vite est limité à 768 Mio.

## Exploitation

```bash
just content-workspace-plan
just content-workspace-check
just content-sync-status
just content-runtime-status
just content-runtime-logs
just content-runtime-check
just content-runtime-readonly
just content-runtime-smoke
```

Les trois mutations — création du workspace, nouvelle session Mutagen et restart runtime — exigent des approbations séparées. Voir `hosts/bluebell/runbook.md`.

## Rollback historique

L’ancienne déclaration `content-dev.service` est conservée sous [`rollback/content-dev/`](./rollback/content-dev/) comme preuve de rollback, pas comme second workload. Les commandes normales ne l’appliquent ni ne l’activent. Sa suppression reste bloquée jusqu’à la certification #763 et une décision de rétention séparée.

## Secrets et sauvegarde

Aucun secret n’est stocké ici. Le bundle contient uniquement des objets Git commités. L’URL `origin` ne contient aucun credential ; #763 fournira l’authentification minimale par un mécanisme séparé.

Mutagen, les caches et `/var/lib/content/runtime` sont reconstructibles. Le workspace Git devient une donnée durable, mais Git sync n’est pas un backup : la couverture Restic et sa restauration doivent être certifiées avant d’ouvrir les écritures lors de #763.

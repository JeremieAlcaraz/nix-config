# Architecture — Surrealist Web privé

Statut : accepté le 2026-08-02 dans [j12zdotcom#1264](https://host.tailnet.example/jeremiealcaraz/j12zdotcom/issues/1264).

## Objectif

Fournir l'application Surrealist Web à l'adresse `https://surrealist.jeremiealcaraz.com` pour consulter et manipuler la base de production J12Z depuis un navigateur connecté au tailnet.

Cette URL désigne l'application d'administration. Elle n'est pas le nom public d'un endpoint SurrealDB brut.

## Décisions

- Surrealist Web et SurrealDB restent colocalisés sur Mimosa.
- SurrealDB conserve son écoute exclusive sur `127.0.0.1:8000`.
- Surrealist est livré comme SPA statique épinglée et reproductible ; aucun Docker ou runtime applicatif supplémentaire n'est introduit.
- Un service Tailscale distinct, `svc:j12z-surrealist`, porte l'accès HTTPS de l'application sur le port 443.
- Le DNS public DNS-only `surrealist.jeremiealcaraz.com` est un enregistrement A vers le TailVIP `192.0.2.20`. La résolution est publique ; l'accès réseau exige Tailscale. Le CNAME initial vers MagicDNS a été remplacé le 27 octobre 2026 car les résolveurs récursifs renvoyaient NXDOMAIN, notamment depuis Homarr.
- Le service Tailscale transmet le TCP 443 brut sans terminer TLS vers Caddy sur `127.0.0.1:8443` sur Mimosa. Caddy présente le certificat du domaine obtenu par challenge DNS Cloudflare.
- Caddy sert la SPA et reverse-proxy uniquement les routes SurrealDB explicitement nécessaires vers `127.0.0.1:8000`.
- Le compte quotidien est un utilisateur SurrealDB database-level `EDITOR` sur `prod/j12z`. Le compte `root` n'est pas utilisé dans le navigateur.
- Le service existant `svc:j12z-surrealdb` sur le port 8000 est conservé comme accès Tailscale pour Surrealist Desktop et les outils opérateur.
- Aucun Cloudflare Tunnel, Funnel ou listener Internet public n'est ajouté.

## Flux réseau

```text
Navigateur autorisé dans le tailnet
  |
  | DNS: surrealist.jeremiealcaraz.com -> TailVIP svc:j12z-surrealist
  | TCP 443 dans Tailscale
  v
svc:j12z-surrealist
  |
  | TCP forward brut, TLS préservé
  v
Caddy sur Mimosa, listener loopback dédié
  |-- routes UI       -> fichiers statiques Surrealist Web
  `-- routes DB       -> http://127.0.0.1:8000
                              |
                              `-- SurrealDB prod/j12z
```

Le navigateur exécute Surrealist. La connexion à la base part donc du navigateur et traverse le service Tailscale ; elle n'est pas une connexion serveur-à-serveur implicite entre la SPA et `localhost`.

## Contrat de routage same-origin

La connexion Surrealist est configurée avec :

```text
Protocol: wss
Hostname: surrealist.jeremiealcaraz.com
Namespace: prod
Database: j12z
Auth level: Database
Role: EDITOR
```

Surrealist 3.9.9 construit automatiquement l'endpoint RPC sous `/rpc` et vérifie la version sous `/version`. Certaines fonctions utilisent des endpoints HTTP dédiés.

| Route | Usage | Traitement cible |
| --- | --- | --- |
| `/rpc` | connexion RPC HTTP/WebSocket, authentification, requêtes, live queries | reverse proxy SurrealDB avec upgrade WebSocket |
| `/version` | détection de version et feature gates | reverse proxy SurrealDB |
| `/health` | smoke check opérateur | reverse proxy SurrealDB |
| `/import` | import SurrealQL/SDK depuis le navigateur | reverse proxy SurrealDB |
| `/export` | export de la base depuis Surrealist | reverse proxy SurrealDB |
| `/graphql` | vue GraphQL lorsqu'elle est activée pour la base | reverse proxy SurrealDB |
| `/ml/import` | import SurrealML | reverse proxy SurrealDB |
| `/ml/export/*` | export SurrealML | reverse proxy SurrealDB |
| toute autre route | navigation et assets Surrealist | fichiers statiques puis fallback SPA vers `index.html` |

Les routes SurrealDB `/signin`, `/signup`, `/sql` ou une publication générale de `/*` ne font pas partie du contrat. Ne pas proxyfier toute l'origine vers SurrealDB : cela entrerait notamment en conflit avec les routes de navigation de la SPA et augmenterait inutilement la surface exposée.

## Compatibilité retenue

La production exécute SurrealDB `3.0.5`.

La release Surrealist `3.9.9` :

- déclare explicitement le support de SurrealDB 3 à partir de `3.0.0-alpha.1` ;
- sélectionne le parseur SurrealQL v3 pour les versions `>= 3.0.0-alpha.1` ;
- utilise `surrealdb.js ^2.0.3` pour les connexions distantes ;
- conserve les vues Query, Explorer, Designer, graphes, fonctions et GraphQL dans l'application web.

Cette lecture de source a été complétée par la validation fonctionnelle de la release réellement empaquetée décrite plus bas.

Référence inspectée : tag officiel `surrealist-v3.9.9`, commit `859d17973fb223b0200d7798a39cb55bb40cc737`.

## Packaging reproductible

Le package statique est défini dans `surrealist-web-package.nix` et exposé par le flake sous `packages.x86_64-linux.surrealist-web`.

Le contrat de provenance est volontairement strict :

- version applicative : `3.9.9` ;
- tag upstream : `surrealist-v3.9.9` ;
- commit : `859d17973fb223b0200d7798a39cb55bb40cc737` ;
- archive source GitHub vérifiée par SHA-256 ;
- dépendances installées depuis le `bun.lock` upstream avec `--frozen-lockfile` dans une dérivation fixed-output ;
- graphe de build web officiel : `bun run build`, soit `tsc && vite build` ; le sandbox Nix appelle directement ces deux outils avec Node.js ;
- résultat : uniquement le contenu statique de `dist/`, avec présence obligatoire de `index.html` ;
- les assets `.wasm` que l'upstream émet gzip-compressés sous une extension WASM sont décompressés pendant l'installation, puis validés par leur magic `00 61 73 6d` afin que `WebAssembly.instantiateStreaming()` reçoive le format attendu.

Le build utilise le binaire officiel `bun-linux-x64-baseline` 1.2.8, correspondant au `packageManager` upstream et vérifié par SHA-256. Le variant baseline reste compatible avec le CPU x86-64-v2 de Magnolia. La date injectée par Vite est fixée à l'horodatage du commit épinglé (`2026-07-31T17:37:02Z`) afin que deux builds produisent les mêmes chunks et les mêmes hashes. Une mise à jour de Bun, de la source ou des dépendances doit faire échouer les hashes plutôt que modifier silencieusement l'artefact.

Aucun endpoint, namespace, database, utilisateur ou secret n'est injecté au build. La connexion reste une configuration locale du navigateur.

### Mise à jour

1. choisir explicitement un nouveau tag officiel ;
2. vérifier la release, le commit, la licence et la compatibilité SurrealDB ;
3. mettre à jour version, révision et hash de l'archive ;
4. reconstruire la dérivation de dépendances et remplacer uniquement son hash attendu ;
5. construire deux fois `.#surrealist-web` sur Magnolia et comparer les chemins de sortie ;
6. exécuter les smokes fonctionnels avant toute activation par Caddy.

### Rollback

Le rollback consiste à rétablir le commit infrastructure précédent, reconstruire `.#surrealist-web`, puis réactiver la génération NixOS précédente lors de la story de publication. Aucun état de base de données n'appartient à ce package statique.

## Modèle d'accès

Deux contrôles indépendants s'appliquent :

1. **Réseau** — `svc:j12z-surrealist:443` est joignable uniquement depuis les membres autorisés du tailnet selon la policy déclarative `ops/tailscale/services.json`.
2. **Base** — SurrealDB exige l'utilisateur database-level `EDITOR` et son secret pour `prod/j12z`.

Le secret :

- est généré et stocké dans SOPS côté infrastructure ;
- n'est jamais inclus dans le build statique, le DNS, Caddy ou la configuration publique du service ;
- est saisi dans Surrealist depuis un navigateur de confiance ;
- doit être rotatable sans reconstruire la SPA.

Surrealist Web persiste sa configuration, y compris les informations de connexion, dans IndexedDB du navigateur. En conséquence :

- ne pas configurer la connexion sur une machine ou un profil navigateur partagé ;
- protéger la session locale du poste ;
- révoquer ou faire tourner le secret après perte d'un appareil ou suspicion de compromission ;
- ne pas exporter une sauvegarde de configuration Surrealist contenant les données sensibles.

Le rôle `EDITOR` peut modifier et supprimer des données et ressources de la base. Il ne possède pas les privilèges IAM de `OWNER`, mais il ne constitue pas un mode lecture seule. Les sauvegardes Restic et le runbook de restauration restent le filet de sécurité contre une erreur opérateur.

L'identité déclarée est `surrealist_editor`. `surrealist-editor.nix` exécute `DEFINE USER OVERWRITE ... ON DATABASE ... ROLES EDITOR` après le démarrage de SurrealDB, puis vérifie une authentification `--auth-level database` sur `prod/j12z`. Le secret SOPS `j12zdotcom_surrealist_editor/password` est transmis par systemd credential et sa rotation relance automatiquement le reconciler.

## Modèle de menace

| Menace | Contrôle |
| --- | --- |
| Accès depuis Internet | TailVIP non routable hors tailnet, aucun Funnel/Tunnel, service limité au TCP 443 |
| Exposition directe de SurrealDB | écoute maintenue sur `127.0.0.1:8000`, proxy sélectif uniquement |
| Mixed content ou WebSocket non chiffré | origine unique HTTPS/WSS avec certificat public valide |
| Compromission du compte `root` | identité database-level `EDITOR` dédiée |
| Vol du secret dans les assets | aucun secret injecté au build ; secret SOPS saisi côté navigateur |
| Vol du profil navigateur | rotation du compte EDITOR, appareils de confiance uniquement |
| Proxy trop large | allowlist des routes DB ; fallback SPA pour le reste |
| Mise à jour Surrealist incompatible | version et hash épinglés, smoke test et rollback |
| Erreur de manipulation via l'UI | sauvegardes existantes, compte non-OWNER, procédure de restauration |
| Panne de Mimosa | Surrealist et la base partagent volontairement le même domaine de panne ; Desktop reste un client alternatif après restauration du host |

## Matrice d'accès attendue

| Origine | Résultat attendu |
| --- | --- |
| Navigateur d'un membre autorisé du tailnet vers `https://surrealist.jeremiealcaraz.com` | application accessible |
| Même navigateur sans identifiants SurrealDB | application accessible, base inaccessible |
| Client hors tailnet vers le domaine | TailVIP inaccessible |
| Internet vers le port 8000 de Mimosa | inaccessible |
| Surrealist Web vers `/rpc` en WSS | connexion et reconnexion fonctionnelles |
| Surrealist Desktop vers `host.tailnet.example:8000` | accès existant conservé |

## Implémentation déclarative de l'endpoint

La story `infra#675` ajoute :

- `surrealist-web.nix`, qui sert le package statique depuis Caddy sur `127.0.0.1:8443` ;
- une allowlist Caddy limitée aux routes SurrealDB documentées, avec support WebSocket natif de `reverse_proxy` sur `/rpc` ;
- le certificat ACME DNS-01 obtenu avec le credential SOPS commun `cloudflare/jeremiealcaraz_dns_api_token` ;
- une unité oneshot idempotente qui maintient l'enregistrement A Cloudflare DNS-only vers le TailVIP sans imprimer le credential ;
- `svc:j12z-surrealist:443` en mode Tailscale TCP brut, distinct de `svc:j12z-surrealdb:8000`.

Le changement Nix, la policy et le registre Tailscale restent déclaratifs. Leur activation, la mutation DNS et la publication `tailscale serve` restent des opérations runtime séparées soumises à approbation explicite.

## Vérifications non destructives

- La configuration NixOS démarre SurrealDB avec `--bind 127.0.0.1:8000`.
- Le service `host.tailnet.example:8000/health` répond dans le tailnet.
- Le service `j12z-surrealist` est déclaré dans `ops/tailscale/services.json` avec le backend `8443`, le port de service `443` et le mode TCP brut.
- Le DNS souhaité est `surrealist.jeremiealcaraz.com A 192.0.2.20`, sans proxy Cloudflare. Revérifier le TailVIP si le service Tailscale est recréé.
- Le code officiel Surrealist 3.9.9 utilise `/rpc`, `/version`, `/graphql`, `/export` et les routes SurrealML listées ci-dessus ; les imports utilisent l'endpoint `/import` du SDK.

## Validation fonctionnelle et sécurité — infra#677

Validation réalisée le 2026-08-03 avec Surrealist Web 3.9.9, SurrealDB 3.0.5 et l'identité database-level `surrealist_editor`.

| Surface | Résultat | Preuve ou limite |
| --- | --- | --- |
| SPA et assets | validé | HTML 200, bundle corrigé et WASM `*-raw.wasm`; rendu Overview sans erreur console |
| Sécurité HTTP | validé | HSTS et `X-Robots-Tag: noindex, nofollow, noarchive` présents |
| `/health` et `/version` | validé | HTTP 200, version `surrealdb-3.0.5` |
| `/rpc` | validé | upgrade WebSocket 101 deux fois, puis requêtes après rechargement complet de la page |
| Query | validé | contexte `prod/j12z`, agrégats métier, fonctions natives, traversée de graphe et transaction annulée |
| Explorer | validé | 29 tables visibles sans ouvrir de données personnelles |
| Designer | validé | graphe des 29 tables et relations rendu dans le navigateur |
| Functions | validé avec limite | vue opérationnelle ; aucune fonction custom actuellement définie |
| Parameters / analyzers | validé avec limite | inventaire sûr via `object::keys`; aucune ressource définie |
| GraphQL | non configuré, documenté | route authentifiée joignable mais HTTP 400 `NotConfigured`; `(INFO FOR DATABASE).configs` est vide. Aucun élargissement n'est effectué dans cette story |
| Export production | validé dans un périmètre contrôlé | export authentifié limité au schéma de `event_registration`, `records=false`, sans utilisateur ni PII |
| Import production | refus attendu | le rôle `EDITOR` reçoit HTTP 403, y compris pour un import vide ; ne pas utiliser root dans le navigateur pour contourner ce contrôle |
| Round-trip import/export | validé hors production | deux instances SurrealDB en mémoire, table synthétique unique, export `--only`, validation, import et comparaison |
| Reconnexion | validé | rechargement navigateur, reconnexion avec la session stockée et nouvelle requête réussie |
| Expiration de session | validé par contrat | `$session.exp` est renseigné et l'identité est déclarée avec une session maximale de 12 h ; une session expirée doit se réauthentifier selon le contrat SurrealDB |
| Rotation | validé | infra#676 a remplacé le secret ; ancien secret refusé localement et en WSS |
| Hors tailnet | résolution actualisée le 27 octobre 2026 | le DNS public renvoie le TailVIP privé ; l'accès réseau reste soumis à Tailscale |
| Fallback Desktop | validé | `/health`, signin database-level et requête authentifiée via `host.tailnet.example:8000` |
| Vue Authentication | non ouverte volontairement | SurrealDB 3.0.5 précède la rédaction systématique des passhash ajoutée en 3.2.2 ; utiliser les inspections ciblées documentées |

La transaction UI de smoke test a créé un schéma et un enregistrement synthétiques dans une transaction explicitement annulée. La vérification suivante a retourné `NONE` pour `issue_677_smoke`. Aucune table ou donnée de test ne subsiste.

Les scripts reproductibles sont :

- `scripts/surrealist-endpoint-smoke.sh` pour l'origine HTTPS, les headers, le RPC, la frontière des routes et le DNS public ;
- `scripts/surrealist-import-export-smoke.sh` pour le round-trip synthétique sur deux bases en mémoire.

Les requêtes métier sans PII validées dans l'interface sont conservées dans [`surrealist-queries.md`](./surrealist-queries.md).

### Limites confirmées

- Le bouton **Import database** est présent dans Explorer, mais l'import est refusé à `EDITOR`. C'est une réduction de privilèges voulue, pas une panne du proxy.
- GraphQL nécessite un `DEFINE CONFIG GRAPHQL` explicite et une décision séparée sur les tables/fonctions exposées. L'activer automatiquement avec `AUTO` élargirait la surface et reste hors scope.
- Les vues Functions et Parameters sont opérationnelles mais vides tant qu'aucune ressource custom n'est définie.
- Surrealist conserve la connexion dans IndexedDB. La connexion temporaire utilisée pour cette validation a été supprimée du profil navigateur à la fin du test.

Références officielles consultées :

- [Authentication — database-level users](https://surrealdb.com/docs/learn/security/authentication/authentication) ;
- [SurrealDB CLI export](https://surrealdb.com/docs/reference/cli/surrealdb-cli/commands/export) ;
- [SurrealDB CLI import](https://surrealdb.com/docs/reference/cli/surrealdb-cli/commands/import) ;
- [DEFINE CONFIG GRAPHQL](https://surrealdb.com/docs/reference/query-language/statements/define/config#define-config-graphql) ;
- [Database functions](https://surrealdb.com/docs/reference/query-language/functions/database-functions).

## Frontières d'implémentation

La décision d'architecture initiale séparait volontairement quatre lots : packaging reproductible, endpoint privé, identité `EDITOR`, puis validation opérationnelle. Ces lots sont désormais réalisés par infra#675, infra#676 et infra#677 sous l'epic infra#674.

Les futures modifications de version, DNS, ACL, Tailscale Serve, privilèges ou exposition GraphQL restent des changements indépendants soumis à leur propre validation et, pour les mutations runtime, à une approbation explicite.

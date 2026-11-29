# Workspaces déclaratifs et convergence par projet — #862

Le module [`ops/remote-workspace/workspace.py`](../../ops/remote-workspace/workspace.py)
prépare un workspace de développement sur un host Debian/Ubuntu actif, par SSH
root. Il réutilise le protocole, les empreintes, le verrou host et le journal de
[convergence v1](host-capabilities-convergence.md). Il ne configure ni service
applicatif, ni gateway, ni canal Telegram.

## Déclaration et compatibilité

L'identité, le placement et les workloads restent dans `inventory.yaml`.
`capabilities.yaml` reçoit la liste facultative `workspaces`, indépendante des
agents. Les exemples fictifs complets sont
[`workspaces.yaml`](../../ops/remote-workspace/examples/workspaces.yaml) et
[`beta-agent.yaml`](../../ops/remote-workspace/examples/beta-agent.yaml).
Ils décrivent deux projets sur le seul host de test `ws862-lab`, un sans agent et
un avec Pi. Ils ne constituent pas de nouveaux inventaires de flotte.

Chaque workspace déclare :

- `project`, unique sur le host ; `service`, vrai `host/workload` local ;
- `root`, `checkout`, `origin` SSH Gitea et `adoption: new|existing` ;
- `variants`, checkouts autonomes nommés `<checkout>.<variante>` ;
- `git_identity` facultatif (`name`, `email`), appliqué en `user.name` et
  `user.email` locaux à chaque checkout. Convention : `<personne> (<host>)` avec
  l'e-mail du compte Gitea, pour rattacher le commit au compte et voir l'hôte
  d'origine. Une identité locale différente déjà présente est un conflit, jamais
  écrasée ; sans déclaration, aucune opération n'est planifiée ;
- `agent: null` ou le nom d'un agent local ;
- `access`, chemins de clé, known_hosts et configuration API préparés ;
- `backup`, contrats, dépôt Restic local initialisé, password-file et état privé.

Les chemins ne peuvent pas se chevaucher entre workspaces, profils, données de
service, credentials et état de backup déclarés. Les références de workloads et
de contrats sont vérifiées. Une ressource historique n'est pas adoptée par sa
seule présence.

`adoption: new` impose `/srv/<projet>-dev/<projet>` et un root absent, sauf reçu
valide de ce module. `existing` permet de conserver un checkout existant, sans
le déplacer ni réinitialiser Git. Son origin, ses contrôles Git, ses propriétaires
et son éventuel `core.sshCommand` doivent être compatibles. Les worktrees liés,
alternates Git et contrôles Git symboliques demandent une préparation séparée.

Un agent nouveau utilise `workspace_ref: <projet>`, réciproque de `workspaces[].agent`.
Il conserve son moteur, ses canaux, ses connexions et ses exécutables.
`development` peut préciser son rôle, son profil, ses ressources et sa référence
de service. Ces options exigent `workspace_ref`. Le
[contrat optionnel #880](remote-workspace-agent-contract.md) impose notamment le
profil privé canonique et l'unique socle Pi `/opt/infra/pi/current/base`.
Un rôle Hermes `existing-service` référence seulement le gateway connu ; il
n'ajoute pas de lanceur de service.

Les YAML historiques avec `workspace` incorporé restent valides et observables,
mais ne sont pas consommés par ce nouveau backend. Aucun des 18 agents existants
n'est converti implicitement. Il s'agit d'une extension compatible : les noms et
identifiants des schémas restent en **v1**.

## Préparation séparée

Le module exige Git et Python ≥ 3.9 disponibles et des credentials préparés hors du
workspace : clé SSH privée `0600`, known_hosts non modifiable par groupe/autres,
configuration API `0600`, détenus par root. Le serveur SSH du forge est fixé par
known_hosts ; le module n'exécute pas de keyscan implicite. Il ne crée ni compte,
clé, token, secret SOPS ni dépôt Restic. Utiliser les procédures existantes de
[secrets SOPS](../guides/secrets-sops.md) et de distribution des credentials.

Le sous-ensemble API consommé est un JSON privé avec `logins`, dont une entrée
`name: Pi-Issues`, `url` et `token`. La valeur n'est jamais incluse dans un plan,
un rapport, un argument de processus ou une exception publique. L'origin API
doit être HTTPS, sans chemin, query ni authentification ; le HTTP de loopback
est réservé aux fixtures locales. Les redirections et proxies hérités sont
refusés. La préparation d'un fichier Tea YAML historique reste une migration
explicite ; le backend ne le réécrit pas.

Le runtime et le socle Pi, ou le CLI et les skills Hermes, doivent être préparés
par leurs modules propres avant `terminal-start`. Un profil créé ne prouve pas
leur chargement réel. Le binaire TUIOS préparé doit annoncer la version et le commit de
[`ops/tuios/release.json`](../../ops/tuios/release.json), joint au bundle distant
(`just tuios install <host>` l'installe depuis ce pin).
Le chemin vient de `executables.tuios` pour un agent, sinon de
`tuios_executable`, facultatif, ou `/usr/local/bin/tuios` par défaut.

Ce backend utilise root comme les transports actuels. Les profils organisent
l'état des projets ; ils ne constituent pas une isolation Unix entre processus
exécutés avec ce même compte. L'isolation des comptes et les autres OS demandent
un backend adapté. Aucun Nix n'est exécuté depuis Marigold.

## Plan et application

La commande de plan suivante observe réellement le host et les ressources.
Elle ne crée ni checkout, fichier de configuration, journal persistant, agent ou
session TUIOS. Le transport transmet son code dans un répertoire temporaire.
Remplacer `<host>` et `<projet>` par une déclaration locale réelle :

```sh
just capabilities validate
just workspace plan <host> <projet> > /tmp/workspace-plan.json
# Examiner resources, operations, blocked, source_sha256 et sha256.
just workspace apply <host> <projet> --plan-file /tmp/workspace-plan.json --plan-sha256 <sha256>
just workspace plan <host> <projet>
```

Le même contrôleur est accessible avec
`just capabilities plan <host> --observed --capability workspace --project <projet>`,
puis `apply` avec `--capability workspace --project <projet> --plan-file ...` et
l'empreinte examinée. Sans `--observed`, `capabilities plan` reste hors ligne.
Un apply global ou une sélection sans projet n'est pas un déploiement de workspaces.

L'empreinte lie déclaration projetée, schémas, modules, cible et observation.
Le contrôleur relit sources et déclarations avant SSH. Sous le verrou
`/var/lib/infra/host-capabilities/.lock`, la cible refuse un plan périmé. Elle
recontrôle les prérequis et l'observation avant chaque effet et confirme chaque
opération après lecture du résultat. Un origin différent, un lanceur altéré,
un lien de répertoire ou une propriété incompatible est un conflit. Une
permission inconnue et un credential non préparé restent `unknown` et bloquent
l'application.

Le clone est préparé dans `.stage-<projet>-<id>` puis renommé. Les branches, le
HEAD courant, les modifications suivies et les fichiers non suivis d'un checkout
adopté sont conservés. Le module configure seulement l'accès SSH dédié, les
répertoires, contextes et lanceurs propres au workspace, ainsi que son reçu
`.infra-workspace.json`. Les contextes/lanceurs étrangers sont refusés.

La composition du profil Pi ajoute le socle à `packages` sans remplacer les
settings ni lire/réécrire `auth.json`. Le lanceur utilise `PI_CODING_AGENT_DIR`,
`--session-dir` propre à la variante et un contexte ajouté. Pi conserve sa décision
native de confiance projet ; aucun `--approve` implicite n'est ajouté. Hermes
utilise un `HERMES_HOME` privé et son lien de skills, sans commande gateway.
Sans agent, le lanceur ouvre un shell propre au checkout.

Un second passage conforme retourne `unchanged`, `changed: 0`, sans clone,
écriture du profil, du reçu ou du journal. Le journal par projet est
`/var/lib/infra/host-capabilities/workspaces/<projet>/events.jsonl`, privé et borné.
Il contient des identifiants techniques, pas de settings, sessions ou erreurs
brutes. Les deadlines empêchent une attente indéfinie.

Une coupure ou un résultat `partial/unknown` impose une nouvelle observation.
Un staging reste visible et bloque le rejeu. Le module n'efface ni staging,
checkout ni données pour se rendre conforme. Une création interrompue avant le
reçu exige une investigation et une adoption explicite adaptée ; aucun replay
ni rollback de données automatique.

## Accès Git et API autonomes

```sh
just workspace access-check <host> <projet>
```

La vérification tourne sur le host, sans agent SSH du Mac, configuration Git
système/globale, proxy HTTP ou token hérité. Git emploie la clé et known_hosts
explicitement préparés, avec `BatchMode`, `IdentityAgent=none` et
`IdentitiesOnly=yes`. L'API confirme le dépôt puis l'accès borné à ses issues.
Une erreur produit une preuve `unknown`, jamais une absence.

`requested_operations` expose l'intention. Un contrôle en lecture ne certifie
pas les droits d'écriture et n'appelle pas de mutation réelle pour les déduire.
Le serveur reste propriétaire des permissions : un token commun ne devient pas
plus restreint grâce au YAML. Les tests de push, scopes, refus et révocation sont
exclusivement effectués sur les comptes/dépôts fictifs de la recette isolée.

## Backup Restic et restauration probante

```sh
just workspace backup <host> <projet>
# Utiliser l'identifiant COMPLET de la réponse, jamais « latest ».
just workspace restore-check <host> <projet> --snapshot <id-complet>
```

Le dépôt Restic et son password-file sont externes aux sources ; l'état doit être
un répertoire root `0700` déjà préparé. Le module copie les sources dans un staging
privé, compare modes, octets et liens avant/après copie, puis sauvegarde cette
copie cohérente. Les sources comprennent le checkout principal, ses variantes,
les sessions workspace et le profil Pi privé prévu par #880. Le profil et SQLite
Hermes restent sous leur contrat natif séparé, avec #885.

Les dépendances, caches, builds et noms de credentials usuels sont exclus
(`.env*`, `auth.json`, `.ssh`, clés, `.npmrc`, `.netrc`, etc.). L'arbre `.git` est
conservé intégralement, y compris les branches nommées `build` ou `target` ; ses
liens et alternates externes sont refusés. Les liens ordinaires sont mémorisés
sans suivre leur cible. Les exclusions sont structurelles, **pas un audit du
contenu** : l'historique Git et les conversations peuvent contenir ce qui y a été
enregistré. Aucun audit de secrets n'est déclaré réussi.

Le résumé de Restic 0.14 peut contenir un préfixe court. Le module le résout vers
un seul identifiant complet et vérifie host, tag projet et source avant d'émettre
le reçu. Une réponse incertaine ne déclenche aucun nouveau backup. Après lecture
de l'état privé, un snapshot complet déjà créé peut être réconcilié explicitement :

```sh
just workspace backup-reconcile <host> <projet> --snapshot <id-complet>
```

Cette commande exige le staging exact, son manifest, l'identité du snapshot et
une restauration vérifiée ; elle ne lance pas `restic backup`. Un staging non
prouvable demeure en conflit.

`restore-check` restaure dans un **nouveau** `restore-check-<id>` privé. Il compare
le manifest avec le reçu, tous les octets, modes et liens, puis exécute Git fsck.
Il ne remplace pas le workspace vivant, n'importe pas de credentials configurés,
ne lance pas d'agent et ne restaure pas de données applicatives. Le répertoire de
preuve est conservé. Aucun timer, prune, forget ou promotion de restauration
n'est implicite.

## Commande Mac et sessions persistantes

```sh
just workspace terminal-plan <host> <projet>
# Activation explicite après préparation et revue :
just workspace terminal-start <host> <projet>
# Dans un vrai terminal du Mac :
just workspace attach <host> <projet>
# Variante indépendante :
just workspace terminal-start <host> <projet> --variant review
just workspace attach <host> <projet> --variant review
```

`terminal-plan` retourne l'argv SSH et un bloc d'alias ; il n'édite pas
`~/.ssh/config`. `attach` est la commande Mac commune et exige un vrai TTY.
Elle attache une session existante. `terminal-start` crée explicitement une session
headless et son lanceur ou réutilise le même ID ; la variante possède son checkout,
contexte et dossier de sessions. Le reçu privé `.tuios/` empêche de reprendre une
session étrangère qui porte seulement le même nom. Une création incertaine exige
observation ; pas de doublon ni redémarrage pour la contourner.

Le daemon existe indépendamment de la connexion SSH. Une fermeture du client ne
le redémarre pas et ne recrée pas la session. Les profils Pi restent propres au
projet ; les sessions diffèrent par variante. Aucun `tuios hosts sync` ni
redémarrage du daemon Jasmine n'est inclus.

## Validation et périmètre des preuves

Les régressions hors ligne sont dans
[`test-remote-workspace-runtime.py`](../../tests/inventory/test-remote-workspace-runtime.py),
ajoutées à `just capabilities-test` et aux guardrails. Les recettes réelles,
**dry-run par défaut**, sont
[`integration-remote-workspace.py`](../../tests/inventory/integration-remote-workspace.py)
et [`integration-remote-workspace-transport.py`](../../tests/inventory/integration-remote-workspace-transport.py).
Leur mutation est bornée au host jetable `ws862-lab`, avec `--apply` explicite.
Elles ne provisionnent ni ne détruisent de conteneur.

La recette utilise le provider temporaire existant, Debian 12.12, Git, Restic
0.14, Gitea 28.4.0 lié exclusivement au loopback et TUIOS 0.12.1/850335c0 (pin de
l'époque de la recette).
Gitea possède sa base SQLite, ses deux dépôts fictifs, deux clés Git et des
comptes/tokens API séparés. Son credential de bootstrap privé est sous
`/root/ws862-tests/bootstrap-credential.json`. Il ne provient pas de la forge réelle.
Le helper `fixture --fixture-root <répertoire-neuf-hors-Git> --apply` produit un
petit inventaire de test et ses `definitions.json`. Copier modules Python,
recette et définitions dans le CT ; `prepare --definitions-file ... --apply`
prépare les seules données fictives. Utiliser ensuite le contrôleur avec cette
racine de test pour plan/apply, puis `verify --apply` dans le CT.

La preuve PTY s'exécute depuis le Mac avec `--fixture-root ... --output-dir
<répertoire-neuf-hors-Git> --apply` : deux attaches/déconnexions, client observé,
ID de session et PID du daemon identiques. Les captures restent privées hors Git.
Une reprise de recette requiert `--resume` explicite après observation ; elle
vérifie l'issue, le push et les snapshots déjà présents au lieu de les rejouer.

Ces preuves couvrent la préparation, Git/API autonome, Restic et le transport
TUIOS communs. Le profil Pi de la fixture est préparé, **sans certification d'un
CLI Pi actif**. Elles ne remplacent pas les pilotes #871/#879, le chargement réel
#863, l'intégration Hermes #885 ni les livraisons #882/#897/#878. Aucun host
applicatif existant n'est adopté ni activé par cette livraison. Le nettoyage du
CT et de son appareil Tailscale reste suivi séparément, par identité exacte.

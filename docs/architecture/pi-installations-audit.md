# Audit des installations Pi et cible de convergence

Audit infra#865, sous [infra#864](https://host.tailnet.example/jeremiealcaraz/infra/issues/864). Relevés du **6 novembre 2026**, à partir de 08:28 UTC. Statut : audit corrigé pour revue ; convergence Pi non exécutée. Une intervention Node distincte, demandée après l'audit, est consignée ci-dessous ; les tableaux conservent les observations initiales.

## Conclusion et décisions proposées pour la suite

La flotte utilise trois versions de Pi et plusieurs modes de lancement : **0.75.4** sur Aster, **1.4.0** pour le CLI de Marigold et Jasmine, **0.84.1** pour les intégrations applicatives inspectées. Aucun `pi` n'est dans le PATH du shell SSH root par défaut des six conteneurs ; les consommateurs utilisent des chemins explicites ou importent le SDK.

La cible retenue pour **le CLI global et les SDK applicatifs** est `@earendil-works/pi-coding-agent@1.4.0`, version déjà installée sur Marigold et Jasmine, avec **un seul socle `base`** distribué par `agents`, installé par `infra` et complété par le `.pi` de chaque projet. Cette cible est un pin d'audit, pas une affirmation sur la dernière version publiée. Le runtime Node Linux proposé est **24.14.0**, déjà utilisé sur Anemone et compatible avec l'exigence `>=24` du package `.pi` MimiFit. Le minimum du package Pi observé est `>=22.19.0` ; `chat-pi` demande `>=22.23.1`. La matrice finale Node/Pi/extensions reste à valider dans #867/#868. Marigold conserve son Node actuel pendant ce chantier, sans downgrade implicite.

**Les SDK doivent eux aussi être alignés sur Pi 1.4.0.** Le peer actuel `>=0.84.1 <0.85.0` de `@jeremie/chat-pi` est un écart à corriger : adapter et tester `ai-sdk`, puis les dépendances et locks des applications, est un critère obligatoire de #868. MimiBook nécessite le portage de son provider SDK direct. Une installation npm globale du CLI ne change pas les imports ESM d'une application ; chaque application conserve sa résolution normale de dépendances. Aucune exception SDK permanente n'est retenue, et un consommateur SDK à 0.84.1 ne sera pas déclaré convergé.

L'audit a trouvé **Buttercup : Node 22.14.0 < 22.19.0**, malgré la présence de Pi 0.84.1 et un service actif. À la demande de l'utilisateur, cette incompatibilité a été corrigée après l'audit : **Node 22.23.4**, dernière révision officielle de la branche 22 au moment de l'intervention. Cette réparation ciblée ne constitue pas la convergence Pi ni un passage à la proposition Node 24 de la flotte.

### Intervention Node Buttercup, après l'audit

Le 6 novembre 2026 à **09:16:25 UTC**, `just mimibook-node-upgrade apply` a remplacé uniquement le Node de MimiBook. Le SHA256 de l'archive Linux x64 a été vérifié contre les [sommes officielles](https://nodejs.org/dist/v22.23.4/SHASUMS256.txt). Avant arrêt : vérification des versions, imports Pi et `node:sqlite` sans session/base ouverte, pnpm 11.20.0 en cache avec réseau désactivé. Le timer de backup a été suspendu pendant la bascule puis rétabli.

Contrôle indépendant après intervention : Node **22.23.4**, **10 processus Node** du service utilisant le runtime courant, service et timer Restic actifs ; routes `/__health`, `/`, `/review/`, `/cover/` vérifiées, ouverture HTTPS canonique réussie dans un navigateur. Aucun appel modèle, installation de dépendances, migration de données ou changement de credentials. L'ancien Node est conservé sous `/opt/infra/mimibook/node.before-22.23.4`, les anciens pins sous `node-upgrade/runtime-versions.before.conf` et le reçu sous `node-upgrade/receipt.json`. `just mimibook-node-upgrade status` lit ce reçu ; un apply déjà journalisé refuse d'être rejoué. Quatre tests des refus avant arrêt et la suite locale `test-mimibook-live.sh` passent. Voir la [procédure Node](../../hosts/buttercup/services/mimibook/README.md#réparation-ciblée-de-node).

## Méthode, preuves et limites

Trois niveaux sont utilisés : **observé** pour une lecture faite pendant cet audit ; **déclaré** pour une source du dépôt ou un contrat lu ; **non vérifié** lorsque la preuve manque. « Observé » sur une version SDK signifie manifeste installé dans la vue du service, pas introspection du code déjà chargé en mémoire.

- Marigold : `command -v`/résolution du binaire, `node --version`, `pi --version`, manifeste npm installé, chemins et ressources du harness.
- Conteneurs : scripts Python transmis à `python3 -` par SSH, sans fichier distant créé. Lectures bornées de manifestes, settings sélectionnés, lanceurs, métadonnées de répertoires, propriétés systemd et identité des processus Node/Pi. Aucun nom ou contenu de conversation collecté.
- Versions CLI : uniquement `--version`, avec le Node explicite et le compte du consommateur : root sur Aster/Jasmine ; `pi-telegram-channel` sur Anemone. Aster écrit sa version sur stderr et retourne 0 ; ce comportement a été distingué d'une absence de version.
- Les six conteneurs ont été joints. SSH avec vérification de clé a fonctionné pour Aster/Jasmine/Anemone. Les noms FQDN de Buttercup/Heather/Jonquil ont refusé la vérification de clé du client ordinaire ; les lectures ont ensuite utilisé `tailscale ssh root@<host>` avec l'identité vérifiée du tailnet. Aucune désactivation de la vérification de clé.
- Heather/Jonquil : les `BindPaths` systemd exposent les dépendances uniquement au service. La première recherche depuis le shell root ne les voyait pas. Les manifestes ont ensuite été lus via `/proc/<MainPID>/root/srv/<projet>/repo/node_modules`, puis comparés au cache de dépendances. Une erreur `MODULE_NOT_FOUND` dans le shell n'a donc pas été classée comme absence dans l'application.
- Aucun installateur, check applicatif à effets de bord, redémarrage, appel modèle, restauration, accès au contenu d'un fichier de credentials, ni lecture de transcript. Les listes de ressources constatent leur présence ; elles ne prouvent pas toutes leur chargement effectif. Aucun `DefaultResourceLoader.reload()` n'a été exécuté pour cet audit, car il peut charger du code de projet et installer des packages manquants.

Les captures techniques de travail sont locales et temporaires sous `/tmp/pi865-*`. Les faits nécessaires à la revue sont conservés ci-dessous ; ces fichiers temporaires ne sont pas une dépendance de la procédure future.

## Matrice des consommateurs

Les versions Node ci-dessous proviennent des exécutables ciblés et de l'identité des processus actifs. Les versions déclarées viennent des manifests/locks/configurations associés ; leur concordance ne vaut pas test fonctionnel.

| Consommateur | Mode et compte effectif | Pi déclaré → observé | Node observé | Situation et lanceur |
|---|---|---|---|---|
| Marigold | CLI interactif, `jeremiealcaraz` | runtime npm stable selon runbook → **1.4.0** (`--version` et manifeste) | **26.13.0**, `/opt/homebrew/bin/node` | `~/.local/share/npm/bin/pi` → package npm officiel, `dist/bundle/cli.js` ; harness personnel actif |
| Aster pilote MimiRelation | CLI sous TUIOS, `root` | `pilot.json` **0.75.4** → **0.75.4** (manifeste et wrapper `--version`) | **22.19.0**, `/opt/node-v22.19.0-linux-x64/bin/node` | processus Pi actif, cwd `/srv/pi-worker/runs/mimirelation-tuios-pilot/repo` ; `launch.sh` → `/opt/pi/pi` |
| Aster worker partagé | CLI/task runner, root selon les scripts | construction depuis un checkout Pi → package actuel `/opt/pi` **0.75.4** | runtime dédié **22.19.0** ; Node du shell **20.19.2** | partage le wrapper du pilote ; profil personnel répliqué présent. Aucun autre processus Pi constaté ; service `oss-observatory-github-stars` inactif lors du relevé |
| Jasmine développeur | CLI sous TUIOS, `root` | package/lock outils **1.4.0** → **1.4.0** (`--version` et manifeste) | **22.23.3**, `/opt/infra/mimirelation/node/bin/node` | Pi actif, cwd `/srv/mimirelation-dev/mimirelation` ; `launch.sh` → `/opt/infra/mimirelation-dev/node_modules/.bin/pi` |
| Jasmine expérimentation Pi engine | SDK, service démo exécuté en root (`User` systemd vide) | package expérimental **0.84.1** → **0.84.1**, `chat-pi` **0.3.1** | **22.23.3** | `mimirelation-pi-engine-demo.service` actif, cwd `/srv/mimirelation-dev/mimirelation.pi-engine` ; distinct du CLI développeur et du service canonique `mimirelation` |
| Anemone Telegram MimiFit | daemon + worker SDK, `pi-telegram-channel` | release **0.84.1** → **0.84.1** (manifeste et CLI sous ce compte) | **24.14.0** | `pi-telegram-channel.service` actif ; Node et dépendance dans la release `/opt/pi-telegram-channel/current` ; produit épinglé `/opt/mimifit-pi/current` |
| Anemone Web MimiFit | SDK via `chat-pi`, `mimifit-pi-web` | package/lock **0.84.1** → **0.84.1**, `chat-pi` **0.3.1** | **24.14.0** | `mimifit-pi-web.service` actif ; entrypoint `product/apps/assistants/pi-web/dist/src/server.js` dans `/opt/mimifit-pi-web/current` |
| Buttercup MimiBook | SDK direct, `mimibook` | manifests/lock du projet **0.84.1** → **0.84.1** dans le store pnpm | **22.14.0**, `/opt/infra/mimibook/node/bin/node` | `mimibook.service` actif, cwd `/srv/mimibook/repo`, chat sous `apps/book-pdf-review/chat` ; **Node inférieur au minimum Pi** |
| Heather MimiHome | SDK applicatif, `mimihome` | package/lock **0.84.1** → **0.84.1**, `chat-pi` **0.4.0** | **22.23.1**, `/opt/infra/mimihome/node/bin/node` | `mimihome.service` actif ; `/srv/mimihome/repo`, dépendances bind-montées depuis `/var/cache/mimihome/deps-workspace/node_modules` |
| Jonquil MimiJob | SDK applicatif, `mimijob` | package/lock **0.84.1** → **0.84.1**, `chat-pi` **0.3.1** | **22.23.1**, `/opt/infra/mimijob/node/bin/node` | `mimijob.service` actif ; `/srv/mimijob/repo`, dépendances bind-montées depuis `/var/cache/mimijob/deps-workspace/node_modules` |
| Marigold, dépôt AI SDK | bibliothèque de développement, pas un service Pi supplémentaire | `packages/chat-pi` **0.4.0**, peer Pi `>=0.84.1 <0.85.0`, dev/lock **0.84.1** | moteur du package : `>=22.23.1` | contrat et code relus localement ; aucune session SDK créée pendant l'audit |

Repères d'observation distants : premier relevé Aster/Jasmine/Anemone à **08:28:55 UTC**, Buttercup/Heather/Jonquil à **08:29:11 UTC**. Les lectures de précision ont suivi dans la même intervention. Les `MainPID` utilisés pour la vue systemd étaient 27010 (Heather), 27066 (Jonquil) et 302 (Web Anemone) ; ces PID sont éphémères et doivent être redécouverts lors d'un contrôle ultérieur.

Les manifestes vus par le service Heather et Jonquil concordent avec les pins de leur `package.json` et du lock local inspecté. Empreintes des locks distants : Heather `9beb3a2c9390be953a1c2a4303bc8cc8bdb2408add2b1a1435a6226c6c7f40eb`, Jonquil `88e3017b58450e3a2149548f8fd6bc3086c4b4ca688d3e97dffb3785ecdb0dec`. Aucune équivalence intégrale de tous les lockfiles locaux/distants n'est revendiquée.

## Ressources, providers et état par consommateur

Les modèles ci-dessous sont les **défauts de configuration** lus ou déclarés. Leur disponibilité actuelle et le modèle effectivement choisi par chaque session restent non vérifiés : aucun appel provider ni lecture de conversation.

### Marigold

Le `PI_CODING_AGENT_DIR` observé dans la session vaut `~/code/agents/harness/pi`, conformément au runbook ; les chemins de ressources du `settings.json` sont liés au Mac. Le défaut de configuration observé est `magpie/codex/gpt-6.1-terra`, sans vérification du modèle choisi par chaque session. Le binaire est bien un package npm officiel, sans lien vers un checkout source. Le lien observé `~/.pi` aboutit à `~/code/agents/runtime/pi` ; `~/.pi/agent` n'existe pas dans cette vue. Il faut donc préserver le choix explicite du harness, sans déduire son répertoire depuis le seul emplacement par défaut.

Le harness contient des packages d'intégration, extensions locales, prompts et skills partagés. Les outils de poste et credentials personnels qu'il référence ne sont pas une définition de `base`. Les projets locaux possèdent déjà leurs ressources : `infra/.pi/skills`, MimiFit `.pi/extensions/mimifit` et son skill assistant, MimiBook `book-workflow.mjs` et six skills éditoriaux, MimiHome/MimiJob `gridflow-data.ts`.

Les sessions du harness sont sous `harness/pi/sessions` et `sessions-archive` selon le runbook ; état distinct sous `runtime/pi` et `runtime/pi-memory`. Présence du répertoire sessions observée, contenus non lus. La configuration du backup Marigold essentials inclut `~/c` et n'exclut pas globalement ces répertoires : couverture **déclarée**, fraîcheur/restauration non vérifiées ici. Cela n'établit pas que tous les emplacements privés du Mac doivent être exportés.

Sources : runbook `agents/harness/pi/RUNBOOK.md`, `settings.json`, [backup Marigold](../backups/MARIGOLD-ESSENTIALS.md) et son `.restic-ignore`.

### Aster : séparer le pilote actif du profil répliqué

Le pilote utilise `/srv/pi-worker/runs/mimirelation-tuios-pilot/profile`, mode `0700`, propriétaire root. Défaut observé `clover/gpt-6-luna`. Son lanceur désactive **extensions, skills, prompt templates et thèmes**, ajoute `context.md`, fixe le Node et range les sessions dans le sous-répertoire `sessions`, également `0700`. Ces options empêcheraient un futur socle et `.pi` de se charger automatiquement. L'auth est un lien vers `/etc/pi-worker/pi-harness/auth.json`, fichier `0600` ; le catalogue modèles pointe vers le harness répliqué. Seules ces métadonnées ont été lues.

L'autre profil présent, `/srv/pi-worker/runtime/agents/harness/pi`, contient de nombreuses extensions et packages du Mac, dont des intégrations Proxmox, navigateur, Plannotator et Gitea. Son `settings.json` annonce `magpie/codex/gpt-6.1-terra` ; le pilote impose Clover sur sa ligne de lancement. Ce contraste est un écart entre profils, pas la preuve que le worker utilise Magpie. Les chemins réécrits et les ressources copiées restent couplés au harness personnel.

Les scripts d'installation construisent des tarballs depuis le checkout Pi local puis installent `/opt/pi`; ils ne réalisent pas le futur contrat npm global officiel. `/opt/pi.previous`, les anciens runs et leurs versions éventuelles n'ont pas été inventoriés exhaustivement. Leur contenu est historique/non vérifié et ne doit pas être supprimé à partir de ce rapport.

Le pilote est explicitement jetable et **non sauvegardé** dans son runbook. Les autres runs et leurs changements non poussés n'ont pas de couverture certifiée par cet audit. Une migration devra prévoir leur conservation avant de remplacer le wrapper partagé.

Sources : [pilote](../../hosts/aster/services/pi-dev-pilot/README.md), `pilot.json`, `launch.sh`, [runbook](../../hosts/aster/runbook.md), `scripts/install-pi-release.sh` et `scripts/sync-pi-runtime.sh`.

### Jasmine : CLI canonique et SDK expérimental séparés

Le profil du CLI `/srv/mimirelation-dev/profile` est `0700`, root ; settings `clover/gpt-6-luna`, listes packages/extensions/prompts vides, deux skills présents : `contextual-commit`, `read-the-damn-docs`. Auth et modèles sont des fichiers `0600`. Le lanceur installé concorde avec celui du dépôt ; il passe `--offline --no-extensions --no-mcp --no-prompt-templates --no-themes` mais **ne désactive pas les skills**. Il conserve `/srv/mimirelation-dev/sessions`, observé `0700`, et l'append système propre au projet.

`/opt/infra/jasmine-pi-dev` est un alias de `/opt/infra/mimirelation-dev` : un doublon de chemin n'est pas une seconde installation. Le package 0.84.1 du checkout `mimirelation.pi-engine`, en revanche, est une dépendance distincte de la démo SDK ; celle-ci possède `chat-pi@0.3.1` avec le peer ancien. Le service canonique tourne sous `mimirelation`, tandis que Pi développeur et la démo sont root.

Le [contrat de backup harmonisé](../../hosts/jasmine/services/mimirelation-dev/harmonize/config.json) couvre checkout canonique, expérimentation, sessions et profil ; il exclut notamment `node_modules`, `.env*`, `auth.json`, clés privées et secrets. Le timer `mimirelation-workspace-backup` est observé actif/enabled ; l'ancien `jasmine-workspace-backup` est inactif/disabled. Aucune restauration nouvelle ni certification de fraîcheur de snapshot. Les anciennes copies documentées sous `/srv/mimirelation/repo` et les conservations Mac restent historiques, sans demande de nettoyage.

Sources : [lanceur](../../hosts/jasmine/services/mimirelation-dev/launch.sh), `package.json`/lock outils, [harmonisation](../../hosts/jasmine/services/mimirelation-dev/harmonize/README.md), expérimentation dans `services/mimirelation-dev/experiment`.

### Anemone : deux canaux et deux états indépendants

Telegram : Node/Pi sous `/opt/pi-telegram-channel/current`, produit sous `/opt/mimifit-pi/current` (release observée `88b370babaee`). Le contrat `isolated-runtimes.json` fixe cwd produit, agent dir `/var/lib/pi-telegram-channel/isolated/mimifit/agent`, sessions dans `.../mimifit/sessions`, `clover/gpt-5.6-luna`, sept outils MimiFit exacts et chemins additionnels vers `.pi/extensions` et `.pi/skills`. Agent dir, auth, modèles et sessions ont les propriétaires attendus ; répertoires privés `0700`, fichiers privés `0600`.

Le produit possède l'extension `mimifit` et le skill `mimifit-assistant`. Le chargeur Telegram relu dans `agents` utilise `SettingsManager` et `DefaultResourceLoader`, retire les extensions du connecteur Telegram et **filtre les skills pour ne garder que les racines projet explicitement autorisées**. Un skill global de `base` ne deviendra donc pas automatiquement visible dans ce worker. C'est une condition d'intégration à traiter dans #866/#868, en préservant ses restrictions applicatives. La liste réellement chargée dans le worker courant n'a pas été demandée au processus.

Web : service `mimifit-pi-web`, release observée `1fa3d627e2c6-node24.14.0`, profil `/var/lib/mimifit-pi-web/agent`, défaut observé `clover/gpt-5.6-luna`. Le code applicatif local crée le SDK avec un **cwd dédié `agentDir/web-cwd`**, une extension produit explicitement ajoutée, sept outils autorisés et un store en mémoire TTL 30 minutes. Déduire le chargement de `.pi` à partir du cwd systemd serait incorrect : le cwd donné au SDK compte aussi. La version déployée de l'adaptateur est 0.3.1 ; les détails du code local ne sont pas présentés comme une introspection de cette release.

Le timer backup MimiFit est actif/enabled. Sa source déclarée est PocketBase `pb_data` ; elle ne certifie pas la sauvegarde des conversations Telegram ni des profils Pi. L'état Web en mémoire ne devient pas durable par installation d'un CLI global. Évaluer séparément la politique de conservation Telegram avant une migration.

Sources : [Telegram](../../hosts/anemone/services/pi-telegram-channel/README.md), `release.conf`, [contrat du worker](../../hosts/anemone/services/pi-telegram-channel/isolated-runtimes.json), backup sous `services/mimifit/backup`, chargeur `agents/harness/pi/packages/pi-telegram-channel/src/isolated/resource-loader.ts`, `mimifit/apps/assistants/pi-web/src/providers/pi.ts`.

### Buttercup : intégration directe et incompatibilité Node

Le profil `/var/lib/mimibook/pi-agent`, propriétaire `mimibook`, mode `0700`, contient settings `clover/gpt-5.6-luna`, auth et modèles `0600`. Les ressources de `/srv/mimibook/repo/.pi` sont l'extension `book-workflow.mjs` et les six skills `book-workflow`, `editorial-review`, `evidence-review`, `review-workflow`, `voice-revision`, `web-research`. Le Node réel du service est 22.14.0, comme dans `runtime-versions.conf` ; le Pi installé via pnpm demande au moins 22.19.0.

Le provider local de MimiBook importe Pi directement : `ModelRuntime`, `createAgentSession`, outils personnalisés, `SessionManager.inMemory()`. Il ne passe pas par `chat-pi` ; la résolution de ce dernier retourne `MODULE_NOT_FOUND` dans le chat, ce qui ne rend pas Pi absent. Il ne faut donc pas appliquer mécaniquement une migration de l'adaptateur AI SDK à MimiBook. Le chargement effectif des ressources de chaque session, créé avec son propre cwd, reste à vérifier au pilote.

Les sessions/propositions Review Core sont durables en SQLite sous `/var/lib/mimibook`, avec les workspaces de proposition selon le [contrat de backup](../../hosts/buttercup/services/mimibook/backup/README.md). Le timer Restic est actif/enabled. La mémoire de la session Pi et les données Review Core ont des responsabilités différentes ; aucune conversation/base n'a été lue. Les credentials ne doivent pas être migrés via le socle.

Sources : [runtime épinglé](../../hosts/buttercup/services/mimibook/runtime-versions.conf), `mimibook/apps/book-pdf-review/chat/src/ai/providers/pi-coding-agent.ts`, ressources du projet et manifestes/lock locaux.

### Heather et Jonquil : SDK sous montage systemd

Ces consommateurs supplémentaires apparaissent dans les dépendances à Clover des inventaires. Les services actifs utilisent les comptes `mimihome`/`mimijob`, cwd `/srv/<produit>/repo`, Node 22.23.1 et des dépendances montées depuis `/var/cache/<produit>/deps-workspace/node_modules`. Pi 0.84.1 et `chat-pi` 0.4.0/0.3.1 ont été observés **dans la vue du service et dans ce cache** ; la recherche dans le répertoire vide du shell seul est insuffisante.

Leurs profils `/var/lib/<produit>/agent` sont `0700`, sous le compte du produit, avec défaut `clover/gpt-5.6-luna` et modèles `0600`. Les templates déclarent `GRIDFLOW_PI_AUTH_PATH=/run/<produit>/auth.json` ; l'absence d'`auth.json` dans l'agent dir n'est pas une absence de credentials. Les valeurs privées n'ont pas été lues. Chaque projet possède `.pi/extensions/gridflow-data.ts` ; les factories applicatives locales configurent le chargeur, des outils métier bornés et des sessions Pi en mémoire. Les protections d'outils et la sélection de modèle doivent survivre à l'alignement.

Leurs timers Restic sont actifs/enabled. Les backups déclarés couvrent PocketBase ; ils ne démontrent pas de conservation des conversations Pi en mémoire ou des profils hors PocketBase. La persistance des données métier suit le contrat de chaque application.

Sources : `hosts/{heather,jonquil}/inventory.yaml`, `services/{mimihome,mimijob}/{check-runtime.sh,install-runtime.sh,runtime.env.template}`, runbooks backup et code applicatif `assistant/{app.ts,pi-runtime.ts}` lorsqu'il existe.

## Autres références et historiques

La recherche dans tous les inventaires, les fichiers hôtes citant `pi-coding-agent`, `PI_CODING_AGENT_DIR`, `/opt/pi/pi`, `createAgentSession` ou `chat-pi`, et les dépôts applicatifs connus a été croisée. Elle découvre Heather/Jonquil au-delà de la liste initiale ; elle ne garantit pas la détection de tout checkout non déclaré de la flotte.

- **Wisteria** : inventaire/README déclarent l'ancien POC Pi microVM retiré, sans workload actif. Pas de tentative de recréer ou de joindre cette ancienne machine. État courant Proxmox non revérifié dans #865 ; preuve historique dans son dossier de retrait.
- **Cosmos/OSS** : le service s'appuie sur le worker Aster selon la documentation ; aucune installation locale Pi supplémentaire attestée. Exécution de ce bridge et éventuels autres checkouts non vérifiés.
- **Hyacinth** : gateway Hermes déclarée, pas un consommateur Pi identifié dans ce recensement. **Browallia** : plateforme navigateur partagée, sans preuve d'un Pi CLI à migrer. Les changements en cours dans ces dossiers sont hors de cet audit.
- Les alias Jasmine, l'ancien miroir MimiRelation, les sessions archivées Marigold et les anciennes releases Anemone restent des chemins/états distincts des installations actives. Cet audit n'autorise aucune suppression.

## Contrat natif confirmé et conséquences pour `base + .pi`

La documentation officielle a été recherchée puis lue, notamment la [configuration en ligne](https://pi.dev/docs/latest/configuration), et les docs/exemples du package **1.4.0 installé**. Les références `latest` peuvent évoluer ; les règles ci-dessous s'appuient aussi sur cette copie versionnée par le manifeste du runtime. Elles ne sont pas présumées identiques sur 0.75.4/0.84.1.

| Ressource | Règle documentée pour 1.4.0 | Conséquence à intégrer à #866 |
|---|---|---|
| Répertoire global | `~/.pi/agent` par défaut ; `PI_CODING_AGENT_DIR` ou `agentDir` SDK le remplace | « Installation globale » ne fixe pas à elle seule les ressources de tous les comptes/processus. Déclarer explicitement l'emplacement de `base` et conserver l'état privé par consommateur |
| Settings | projet prioritaire ; chemins relatifs depuis agent dir ou `.pi` ; listes de ressources combinées | ne pas transposer le `settings.json` Mac ni supposer que tout tableau/objet suit la même règle |
| Packages | identité par nom npm, repo Git sans ref, chemin local résolu ; entrée projet généralement prioritaire ; `autoload:false` permet un delta de filtre | gérer déduplication et version/périmètre du même package présent aux deux niveaux |
| Skills | première occurrence d'un nom conservée avec diagnostic | un homonyme projet n'est pas une surcharge garantie ; prévenir et vérifier les collisions |
| Extensions | découverte globale/projet et chemins additionnels ; code exécuté dans le processus | vérifier noms d'outils/commandes, provenance et dépendances ; ne pas promettre une priorité universelle |
| `SYSTEM.md` / `APPEND_SYSTEM.md` | fichier projet de même nom prioritaire, sans concaténation avec le global | éviter qu'un append de projet supprime involontairement les instructions du socle |
| Contextes `AGENTS*` | découverte globale et ascendante ; `AGENTS.override.md` remplace dans son dossier seulement ; découverte indépendante de trust | ne pas confondre ces instructions avec les ressources `.pi` |
| Trust | ressources/settings/packages projet protégés ; exception `sessionDir` lu avant trust | déclarer le choix en CLI non interactif ; en SDK vérifier qui résout trust et transmet l'option, sans présumer que le store CLI suffit |
| Sessions | `--session-dir` prioritaire sur variable `PI_CODING_AGENT_SESSION_DIR`, elle-même prioritaire au setting | conserver les emplacements existants ; ne pas les absorber dans le package `base` |
| SDK | `DefaultResourceLoader` standard ou `ResourceLoader` fourni par l'hôte ; overrides et filtres possibles | vérifier cwd, agentDir, `SettingsManager`, chemins additionnels, filtres et allowlists pour chaque produit |
| MCP/codemode | intégrations built-in CLI ; pas automatiquement équivalentes dans une session SDK | ne pas importer les serveurs personnels dans les services pour reproduire le Mac |

Concrètement, démarrer Pi dans `mimifit` doit lui permettre de trouver les ressources communes de `base` et celles de `mimifit/.pi`. Cela demande de référencer `base` depuis le répertoire de ressources du consommateur et d'utiliser le bon cwd ou les chemins additionnels du projet. « Héritage automatique » désigne cette découverte au démarrage, pas une fusion universelle de fichiers ni un ajout automatique d'outils privilégiés. Le tableau ci-dessus précise les règles et les collisions possibles ; les lanceurs et filtres qui empêchent ce chargement devront être adaptés.

Le code `ai-sdk/packages/chat-pi/src/sdk-session.ts` relu utilise `SettingsManager.create(cwd, agentDir)`, construit/recharge un `DefaultResourceLoader`, passe les chemins additionnels, crée une session en mémoire et vérifie **l'égalité exacte des outils actifs** avec l'allowlist. Un socle ajoutant automatiquement des outils peut faire refuser une session. Ce contrat et son peer version doivent être testés ensemble, sans élargir silencieusement les outils de l'application.

Le chargeur Telegram filtre les skills globaux ; le CLI Aster les désactive ; le CLI Jasmine désactive les extensions ; le Web MimiFit choisit un cwd SDK différent. Ce sont quatre raisons distinctes pour lesquelles « installer le même package » ne prouve pas « charger le même socle ».

Références officielles : [settings](https://pi.dev/docs/latest/settings), [packages](https://pi.dev/docs/latest/packages), [skills](https://pi.dev/docs/latest/skills), [SDK](https://pi.dev/docs/latest/sdk), [sécurité/trust](https://pi.dev/docs/latest/security), [variables](https://pi.dev/docs/latest/environment-variables), [source officielle](https://github.com/earendil-works/pi), exemples installés `04-skills.ts`, `06-extensions.ts`, `10-settings.ts`. Aucun exemple n'a été exécuté : certains créent une session, écrivent des settings ou appellent un modèle.

## Candidats pour le socle unique

Ce tableau cadre #866 ; il ne crée aucun package ni profil supplémentaire.

| Élément | Proposition | Motif et propriétaire |
|---|---|---|
| `contextual-commit` | candidat `base`, contenu portable épinglé | déjà présent sur Jasmine ; convention de travail commune, source `agents` |
| `read-the-damn-docs` | candidat `base`, contenu portable épinglé | déjà présent sur Jasmine ; vérifier ses dépendances aux outils disponibles sur chaque consommateur |
| Instructions de travail communes et manifest de ressources | candidat `base`, courts et sans chemins Mac | versionner provenance, contenu et compatibilité dans `agents` |
| Pi CLI, Node, lanceur, PATH, contrôle versions | déclaration et installation `infra` | le package de ressources ne remplace pas le runtime |
| Modèle/provider par défaut | paramètre de déploiement explicite hors ressources communes | Clover déjà employé, modèles différents selon consommateur ; aucune clé dans `base` |
| Skills et extensions métier | `.pi` du projet | MimiFit, MimiBook, Gridflow, règles Review Core restent sous responsabilité produit |
| Gitea et navigateur | ressources projet/contrats d'intégration quand nécessaires | ne deviennent pas des niveaux optionnels d'un second système de profils ; credentials/capacités propres au workload |
| `ops/dev-shell` | conserver l'intégration infra existante, vérifier son utilité par projet | outil de lancement, pas motif pour créer un profil distinct |
| Proxmox, 1Password, Notion, administration Tailscale, outils de bureau Mac | hors `base` | intégrations personnelles ou administration du poste ; pas de copie de l'ensemble du harness |
| Auth, catalogues privés, sessions, index mémoire et backups | état privé existant, hors package | préserver propriétaires et périmètres ; secrets durables via le mécanisme sécurisé existant/1Password |

La mise en commun concerne les **ressources non secrètes**. Un socle de contenu unique ne signifie pas fusionner les comptes Unix, les fichiers d'auth ni les conversations. Les outils techniques de développement ne doivent pas apparaître dans l'allowlist d'un assistant métier par simple héritage.

## Plan de convergence et conditions de passage

| Consommateur | Action préparée pour l'installation, le portage et la convergence | Preuve requise avant de déclarer convergé |
|---|---|---|
| Marigold | conserver CLI 1.4.0 comme référence ; extraire seulement les ressources portables vers `agents/base` selon le contrat à définir | démarrage sans chemins absolus Mac dans l'artefact Linux ; harness personnel et sessions préservés |
| Aster pilote et worker | remplacer ultérieurement la construction depuis checkout par runtime officiel épinglé ; rendre PATH/lanceur cohérents ; remplacer la réplication du harness par `base` + ressources projet ; revoir les `--no-*` | validation hors service avant bascule ; inventaire/conservation des runs non sauvegardés ; vérifier pilote et worker partageant `/opt/pi` ; aucun outil privilégié importé |
| Jasmine CLI | utiliser le runtime global 1.4.0, rattacher les deux skills à la source commune ; revoir les désactivations qui empêcheraient le contrat | préserver cwd, sessions, auth, backup, TUIOS et append système ; ne pas confondre alias et doublons ; contrôle du CLI et de la ressource projet |
| Jasmine démo SDK | aligner sur 1.4.0 après portage et validation de `chat-pi` ; conserver expérimentation séparée | contrat SDK compatible 1.4.0 testé puis pin/lock applicatif révisé ; aucune activation du moteur canonique induite |
| Anemone Telegram | conserver worker, produit et états séparés ; porter le runtime/package et adapter le filtre des skills au contrat accepté | test du worker isolé et absence de boucle Telegram ; sept outils exacts ; conservation sessions ; décision explicite sur leur backup avant bascule |
| Anemone Web | porter `chat-pi` et choisir explicitement les ressources via cwd/chemins additionnels | sept outils exacts, trust, identité des sessions et comportement du store en mémoire inchangés ; validation de la release déployée |
| Buttercup | corriger d'abord le Node sous le contrat applicatif, puis porter le provider SDK direct | respect des moteurs Pi et projet ; tests des outils Review Core et de `.pi` avec les cwd réels ; durabilité SQLite/workspaces et backup préservés |
| Heather/Jonquil | conserver dépendances du service sous montage ; porter SDK/code et locks sans dépendre du CLI global | tester dans la vue du service, outils Gridflow/allowlists, modèle, chemins d'auth et données PocketBase ; les contrôles depuis le shell seul ne suffisent pas |
| Wisteria et anciennes copies | conserver les preuves de retrait/historique | aucun provisioning/nettoyage inclus ; vérifier séparément si une demande de réutilisation survient |

Ordre initial proposé : contrat #866, installation #867, pilote autorisé puis consommateurs un par un. Le [plan accepté](pi-convergence-plan.md) détaille désormais des tâches distinctes de préparation SDK et de pilote Jasmine CLI ; #868 porte la convergence série après ces deux résultats. Jasmine CLI est retenu comme pilote de ressources : déjà 1.4.0, deux skills portables et backup workspace déclaré, avec préservation du checkout canonique. L'écart Node de Buttercup est désormais corrigé ; son portage SDK et la validation des ressources restent à faire. Aster exige une préparation de conservation plus forte et ne doit pas servir de migration aveugle du worker partagé.

Les vérifications d'implémentation devront couvrir chargement effectif de `base` et du `.pi`, trust, collisions, absence de ressource Mac, versions dans le contexte réel, SDK/allowlists et reprise de l'état. Les scénarios synthétiques ou appels modèle éventuels appartiennent aux tâches suivantes avec leur autorisation ; ils n'ont pas été exécutés pour #865.

## Réconciliation de #863 après l'audit

Lors de l'audit initial, [infra#863](https://host.tailnet.example/jeremiealcaraz/infra/issues/863), sous #861, proposait un socle distant à deux niveaux avec Gitea et navigateur en options. Les deux tickets voulaient définir une partie du même kit avec des règles différentes : plusieurs niveaux dans #863, un seul `base` dans #866.

La réconciliation proposée par l'audit a ensuite été acceptée explicitement par l'utilisateur et appliquée dans une opération de suivi séparée : **#866 définit le kit commun une seule fois ; #863 l'utilise dans le workspace distant de #861**, avec l'installation fournie par #867. #863 garde sa parenté #861 et ne définit plus de niveaux concurrents ; la phrase correspondante de #861 est alignée. Gitea et navigateur sont des ressources/capacités du projet concerné avec credentials bornés ; les exclusions d'administration du Mac restent pertinentes.

Cette révision du suivi n'est ni une implémentation du socle ni un déploiement. #865 reste en revue, sans acceptation ni clôture induite. Voir le [plan accepté et les tâches spécialisées](pi-convergence-plan.md).

## Bilan de validation de #865

- [x] Sept machines inspectées, dont six conteneurs ; Heather/Jonquil découverts en plus de la liste initiale.
- [x] Modes CLI/worker/SDK, comptes, lanceurs, versions, Node, profils et ressources identifiés avec distinction déclaré/observé.
- [x] Chemins de sessions et contrats de sauvegarde documentés ; absences de garantie signalées, sans lecture de contenu privé.
- [x] Sources officielles et chargeurs SDK relus ; règle de composition précisée par type de ressource.
- [x] Cible CLI et SDK commune, portages SDK obligatoires et écart Node explicités ; plan par consommateur et candidats `base` proposés.
- [x] Chevauchement #863 expliqué et réconciliation proposée.
- [x] Aucune installation, migration, inférence, restauration ou modification de service réalisée pendant l'audit initial ; la réparation Node ultérieure est consignée séparément ci-dessus.

Restent **non vérifiés par conception** : liste exhaustive de modules chargés dans chaque session active, disponibilité réelle des modèles, comportement fonctionnel du SDK sous 1.4.0, fraîcheur/restauration des backups et inventaire exhaustif des anciens checkouts/releases. Ces limites empêchent de déclarer la flotte convergée ; elles n'empêchent pas de livrer l'audit et préparer le contrat suivant.

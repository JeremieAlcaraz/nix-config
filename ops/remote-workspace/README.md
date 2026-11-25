# Capacités et agents par host — infra#862

Les déclarations sont maintenant dans `hosts/<host>/`, séparées en petits fichiers. La [matrice unique](../../docs/reference/agents-by-host.md) est générée depuis ces déclarations et les inventaires frais. Les réponses des interviews sont [archivées](archive/host-preferences.json) et ne configurent plus rien.

## Organisation

- `inventory.yaml` reste propriétaire de l'identité, de l'OS, des workloads et de leurs dépendances.
- `capabilities.yaml` décrit les capacités locales demandées, les workspaces indépendants des agents et les choix encore incomplets. `assistance` vaut `local`, `shared`, `none` ou `undecided`.
- `agents/<nom>.yaml` existe uniquement sur le host d'exécution : moteur, canaux, connexions et référence `workspace_ref` locale, ou ancien workspace incorporé. Son nom doit être unique dans la flotte. Aucun répertoire vide n'est requis.
- `catalogue.json` définit la nature (`kind`), les prérequis, l'adaptateur disponible et ses limites. Aucune commande shell arbitraire n'est acceptée dans une déclaration.
- `shared-groups.json` conserve les demandes Telegram/métier des groupes Matrix et infra en attente de placement. Après décision, `agent` référencera une vraie déclaration locale. La liste des hosts ciblés vient de leurs `shared_group`, sans seconde liste à éditer.

## Vocabulaire (#921)

« Capability » reste le **contenant** : ce qu'un host demande dans `capabilities.yaml`. Chaque entrée du catalogue porte une nature explicite, `kind`, qui est le mot à employer pour en parler :

| `kind` | Sens | Exemple |
| --- | --- | --- |
| `tool` | Installé et versionné, lancé par une personne, un agent ou un service | `pi` (version dans `ops/pi/release.json`) |
| `service` | Tourne en continu, démarré et surveillé ; renvoie à un workload de l'inventaire | `beeper-server` → workload `hyacinth/beeper-server` |
| `access` | Ce que la machine peut atteindre | `gitea-api` |
| `workspace` | Équipement du workspace distant | `workspace-backup` |

Champs associés : `workload` (requis pour `service`, vérifié sur chaque host qui le demande), `version_pin` et `used_by` (services qui exécutent un tool, par exemple `hermes` → `hyacinth/hermes-gateway`). `just capabilities validate` refuse un `kind` absent ou inconnu, un workload inexistant et un pin introuvable. Renommer `capabilities.yaml` n'est pas prévu : seul le contenant garde ce nom.

**Version cible (#922).** Chaque `tool` et chaque `service` déclare un `version_pin` : `file` + `path` vers la valeur dans un fichier de pins existant, et `format` qui vaut `version` (numéro, par exemple `pi` → `1.4.0` dans `ops/pi/release.json`) ou `commit` (SHA complet de 40 caractères, par exemple `gogcli` → `source_commit` dans `ops/agent-tools/release.json`). Les fichiers de pins restent à leur place, car les installeurs les lisent là. La version de TUIOS est déclarée dans `ops/tuios/release.json`, et un test vérifie que les constantes de `terminal.py` y restent alignées. C'est toujours une version **cible déclarée**, jamais une version observée sur la machine. `access` et `workspace` n'ont pas de version, et `just capabilities validate` refuse un pin absent, mal typé ou introuvable.

Les schémas fermés sont sous [`schemas/remote-workspace`](../../schemas/remote-workspace/). Un champ inconnu est refusé. Les documents YAML sont lus avec `yq`, déjà utilisé dans l'inventaire. La validation JSON Schema utilise `check-jsonschema`, ou sa copie disponible via `uvx --offline` ; aucun téléchargement implicite n'est nécessaire pendant les checks.

## Capacités explicites

| Capacité | Cible |
| --- | --- |
| `remote-access` | Accès SSH non interactif au host |
| `workspace` | Checkout éditable, sessions et profil durables sur le host |
| `git` | Git authentifié sans dépendre de l'agent SSH du Mac |
| `gitea-api` | Compte Bot et token commun `Personal/gitea-workspace` |
| `workspace-backup` | Backup et restauration du checkout, travail non committé, sessions et profil |
| `pi` | Runtime Pi et socle épinglés |
| `hermes` | Runtime Hermes, selon la préparation propre à Hyacinth |
| `tuios` | Sessions terminal qui survivent à une déconnexion |
| `gogcli` | Google pro partagé pour Hermes sur Hyacinth |
| `beeper-cli` | Client Beeper Linux épinglé pour Hermes |
| `beeper-server` | Serveur Beeper stable local sur Hyacinth, requis après le client |

Une capacité absente de `requested` n'autorise aucune désinstallation. `undecided` est explicite ; un nouveau host sans `capabilities.yaml` est affiché inconnu et ne reçoit aucune cible d'installation. Les choix existants : 17 Pi, 1 Hermes, 15 hosts accompagnés par un agent partagé, 15 sans nouvel agent, 2 incomplets.

## Outils Hermes sur Hyacinth — #899

Le profil fermé `agent_tools: {profile: hermes-pro}` sélectionne l’adaptateur
[`ops/agent-tools`](../agent-tools/README.md). Les plans observés et leur
application passent par `just capabilities ... --capability gogcli|beeper-cli|beeper-server`.
Les pins et la préparation des binaires restent explicites. L’installation ne
certifie ni l’authentification ni une permission d’écriture chez le fournisseur.

`agents/*.yaml` peut déclarer des `tool_connections` **en attente**, avec
`integration: null`, `credential_ref: null` et `permissions: []`, vers les
workloads locaux `gogcli` et `beeper-server`. Ces références ne changent pas
`business_actions` et ne déverrouillent pas le catalogue des intégrations métier.
Les exécutables Google et Beeper sont des chemins fixes du profil. Le module
refuse les autres hôtes et les capacités non demandées.

## Commandes

```sh
just capabilities validate
just capabilities plan calendula
just capabilities matrix
just capabilities matrix-check
just capabilities check jasmine
just capabilities-test
```

`validate`, `plan` sans option, `matrix` et `matrix-check` restent hors ligne. Le plan par défaut expose la déclaration et la disponibilité des modules. Le mode explicite `plan <host> --observed --capability pi` compare désormais la cible réelle aux pins (#896). Sans host, `just capabilities` donne le plan hors ligne de la flotte ; les opérations distantes exigent toujours un host unique. `matrix` écrit uniquement la documentation générée. Les checks d'inventaire incluent validation, fraîcheur de la matrice et tests de ce contrat.

`check` ouvre une connexion SSH root non interactive à un seul host actif. Il observe PATH, les exécutables explicitement déclarés et l'existence des chemins déclarés, sans lire de credential, appeler une API ou modifier un service. Les résultats sont bornés : `reachable`, `present`, `metadata-present`, `not-on-path`, `unverified`. Une observation inconnue ou un binaire absent donne le code 1 ; un transport impossible donne 2. La sortie porte toujours `certified: false` : présence d'un fichier, provider fonctionnel, droits Git/API et restauration sont des preuves différentes. Aucune preuve historique n'est transformée en installation actuellement certifiée.

## Installation actuellement reliée

Le catalogue expose **les adaptateurs Pi et workspace sur Debian/Ubuntu**. Le workspace exige une déclaration locale nouvelle, un projet explicite et un plan observé ; sa [procédure complète](../../docs/reference/remote-workspace-runtime.md) sépare convergence, vérification Git/API, backup et lancement TUIOS. `pi_account` sélectionne son compte global ; les 16 hosts compatibles utilisent initialement `root` et `~/.pi/agent`. Cela prépare le runtime global, pas l'identité système d'un assistant applicatif. Les profils applicatifs existants et leurs credentials restent distincts. Aster conserve son transport Tailscale et son compte exacts. `ops/pi/manage.py` lit directement ces déclarations : l'ancien `hosts/aster/pi.json` a été migré, sans double saisie.

```sh
just capabilities plan calendula
# Après revue du plan, reprendre son champ sha256 :
just capabilities apply calendula --capability pi --plan-sha256 <empreinte>
```

L'empreinte inclut le plan, les inventaires, les déclarations, les schémas, le catalogue, le code de l'orchestrateur et celui de l'installateur Pi avec ses pins/lockfiles. Elle est relue avant dispatch. L'apply sélectionné appelle une seule fois l'installateur existant ; aucun retry automatique. Celui-ci refuse les lanceurs étrangers et les releases altérées, conserve les releases précédentes et ne redémarre aucun agent. Après un résultat incertain, observer l'état avant toute nouvelle opération.

Un `apply` global contenant une capacité sans adaptateur **refuse avant toute mutation**. Le plan présente les limitations par capacité. Aucun apply distant n'a été exécuté lors de la migration des déclarations. `just pi` conserve ses commandes existantes, notamment check/rollback ; ses anciennes cibles `pi.json` restent lisibles en repli pour d'autres utilisateurs, avec refus des doublons.

## Convergence observée — Pi (#896)

```sh
just capabilities validate
just capabilities plan calendula --observed --capability pi > /tmp/calendula-pi-plan.json
# Examiner resources, operations, blocked et sha256 dans ce fichier.
# Après autorisation de cette opération runtime et revue de l'empreinte :
just capabilities apply calendula --capability pi --plan-file /tmp/calendula-pi-plan.json --plan-sha256 <sha256>
# Vérification/reprise en lecture seule :
just capabilities plan calendula --observed --capability pi
```

Le protocole `infra.jeremiealcaraz.com/convergence/v1` est fermé par [`convergence-v1.schema.json`](../../schemas/remote-workspace/convergence-v1.schema.json). Chaque ressource expose son état, ses prérequis, ses preuves publiques et les effets proposés. Les états sont `conform`, `absent`, `version-different`, `configuration-different`, `conflict` et `unknown`. Un compte introuvable, un transport impossible ou une permission refusée ne prouvent pas une absence. Un conflit ou un état inconnu interdit toute application du plan. Les prérequis réels (Debian/Ubuntu, architecture Node épinglée et Python ≥ 3.9), la release, `current`/`previous`, le lanceur et chaque configuration de compte sont des ressources distinctes ; `active_processes: unverified` empêche de confondre les tests de chargement isolés avec un agent actif.

L'empreinte du plan observé lie les preuves à cette cible, son transport, ses déclarations, les modules et les pins/lockfiles. Les autres hosts et les fichiers de documentation n'y entrent pas. Le profil d'un compte est prouvé par sa propriété, ses droits et la présence du socle dans `packages`, pas par son mtime ni sa taille : Pi peut réécrire `settings.json` ou créer des sessions entre plan et application sans rendre le plan périmé. Le contrôleur relit les sources avant envoi du bundle ; la cible relit l'état sous verrou avant l'application. Le verrou host (`/var/lib/infra/host-capabilities/.lock`) précède celui de Pi (`/opt/infra/pi/.lock`). Quand le plan approuvé contient une installation, le contrôleur construit le bundle **avant** d'ouvrir la session, donc hors verrous. Sans plan approuvé, la cible attend au plus 900 s la suite du contrôleur en détenant les verrous ; au-delà, elle refuse sans écrire et les libère (`controller-timeout`). Les anciens points d'entrée Pi partagent cet ordre. Une cible conforme n'appelle ni `build()` ni `bundle()`, ne reçoit aucun artefact et ne réécrit ni configuration ni journal. Seul le code de contrôle est transmis ; les sondes SDK utilisent des répertoires temporaires et un environnement vide de credentials hérités.

Le journal `/var/lib/infra/host-capabilities/events.jsonl` conserve au plus 128 événements techniques, en mode `0600`, sans settings ni exceptions brutes. `started` précède l'effet, `confirmed` suit sa vérification et `finished` marque la vérification finale. Un résultat `partial` ou `unknown`, une coupure ou une étape non confirmée impose de relire un **nouveau plan observé**. Si l'état est vérifiable, ce nouveau plan porte `requires_reconciliation: true` ; sa revue et son application explicite constituent la reprise. L'ancienne commande sans plan est bloquée jusque-là. Un staging partiel ou une release altérée reste en conflit et exige une investigation ; aucun effacement, replay ou rollback de données automatique. `changed` compte uniquement les opérations confirmées : il ne borne pas les effets possibles d'une opération `unknown`.

L'adoption sans réinstallation est limitée aux releases gérées dont reçu, arbre, pins, lanceur et chargement concordent. Un lanceur étranger, une installation de workspace à un autre chemin (notamment Jasmine), une propriété incompatible ou un reçu incohérent ne sont pas convertis implicitement. L'ancienne empreinte du plan hors ligne reste acceptée pour le dispatch existant ; elle protège les sources globales mais ne remplace pas le plan observé pour approuver les différences réelles.

### Refus et reprise

Un refus distant affiche un code littéral, jamais le texte d'une exception : `Convergence refusée (remote-refused-<code>)`. Aucun n'est rejoué automatiquement.

| Code | Signification | Reprise |
|---|---|---|
| `remote-refused-invalid-journal…` | `events.jsonl` illisible ou hors format (suffixe éventuel : champ en cause) ; plan et application bloqués | Examiner le fichier sur la cible (aucun secret n'y est écrit), le sauvegarder, puis le retirer après autorisation explicite ; relire un nouveau plan observé |
| `remote-refused-controller-timeout` | Contrôleur silencieux plus de 900 s après `ready` ; rien n'a été écrit | Relire un nouveau plan observé |
| `remote-refused-stale-observed-plan` | La cible a changé depuis le plan | Relire et réexaminer un nouveau plan |
| `transport-or-control-failed` | SSH ou contrôle interrompu | Relire un nouveau plan ; une absence n'est jamais déduite |

Un staging partiel `/opt/infra/pi/releases/.stage-<id>` reste en conflit, par exemple après une coupure SSH pendant `npm ci`. Vérifier qu'aucune convergence n'est en cours (verrous libres), conserver si besoin le dossier pour diagnostic, le retirer manuellement après autorisation, puis relire un nouveau plan. Le moteur ne l'efface jamais lui-même.

Le plan observé n'écrit rien, mais il n'est pas inerte : il exécute le Node de la release courante (après vérification de son arbre) pour le test de chargement SDK, dans un répertoire temporaire et sans verrou. Les liens symboliques sont refusés sur le dossier parent du profil, le profil et `settings.json`, pas au-dessus du répertoire personnel : tous les comptes déclarés sont aujourd'hui `root` ; réexaminer cette hypothèse avant d'ajouter un compte non-root.

Les tests `test-observed-convergence.py` font fonctionner contrôleur et cible dans deux processus locaux, avec de vrais fichiers, verrous et journaux. Ils couvrent installation initiale puis `changed: 0`, absence de build/bundle/transfert d'artefact, préservation des octets/modes/mtimes, modification isolée, adoption, dérive, collision, interruption, perte de réponse, contrôleur gelé, réécriture du profil par Pi et journal corrompu. Le schéma est produit par `scripts/inventory/generate-convergence-schema.py` (`--check` dans les tests) et n'est pas édité à la main. Node/npm/SDK et le transport SSH sont substitués dans ces fixtures. Aucune certification distante, installation sur host actif ou activation ne découle de ces tests.

## Ce qui reste à intégrer avant une installation complète

La [spécification de convergence idempotente (#888)](../../docs/reference/host-capabilities-convergence.md) définit le comportement commun : observer l'état réel, planifier les différences, appliquer uniquement les changements nécessaires et vérifier le résultat. Pi et le workspace commun sont implémentés ; les extensions et migrations de pilotes restent distinctes. La spécification décrit l'adoption de l'existant, les preuves d'un second passage sans changement et les lots d'implémentation. L'extension compatible `workspaces`/`workspace_ref` reste en v1.

Un « adaptateur » du catalogue est simplement un **module d'installation et de vérification partagé**. Le YAML demande une capacité ; le programme choisit le module compatible. L'utilisateur n'a pas à écrire un script par host ni à sélectionner un adaptateur.

La portée des modules et les opérations encore séparées sont explicites :

- Workspaces et Git : le backend commun prépare ou adopte un checkout après plan, puis vérifie l'accès autonome. La migration des sources historiques reste par projet ; aucun miroir Mutagen n'est converti automatiquement. Jasmine et la source Hyacinth restent sans déplacement.
- API Gitea : vérification depuis le host avec configuration privée préparée, sans mutation de preuve sur un dépôt réel. La distribution du token commun et les clés SSH distinctes restent un workflow de credentials séparé. Un droit YAML ne réduit pas les droits serveur du token commun.
- Backup : snapshots Restic et restore-check dans un répertoire neuf, avec manifest, octets/modes/liens et Git fsck. Compléter les contrats manquants et conserver le backup applicatif/natif séparé. Aucun prune/restore vivant/timer implicite.
- TUIOS : lancement et attache communs sur binaire déjà préparé, ID réutilisé et sessions persistantes ; installation du daemon séparée. `tuios-tools` ne remplace pas le daemon. Ne pas redémarrer Jasmine pour adopter une déclaration.
- Hermes : préserver la source, les patches et le gateway ; #885 conserve son activation séparée.
- NixOS : l'installation Pi de Mimosa reste bloquée, en attente d'un adaptateur Magnolia conforme à la procédure cache-first. Aucun Nix sur Marigold.
- Telegram : rattacher ou réutiliser les bots existants, choisir le mode du pilote #882, puis vérifier un seul poller par credential. Un canal demandé ne démarre pas de daemon.
- Actions métier : chaque connexion cible un vrai service `host/workload` ou un host explicite. Pour l'instant `integration: null`, `state: pending`, aucun credential et aucune permission. Une intégration inexistante ne peut pas être déclarée active. Réutiliser les assistants applicatifs avant d'en créer un second.

Le placement/moteur Matrix et infra attend la décision utilisateur. Freesia et Orchid conservent leurs choix incomplets ; l'agent sur téléphone reste à étudier. Le regroupement des conteneurs Matrix ne fait pas partie de cette mise en place.

## Contrat optionnel Pi / Hermes — #880

Le [contrat de sélection](../../docs/reference/remote-workspace-agent-contract.md) définit aucun agent, CLI de développement Pi/Hermes et référence au gateway Hermes existant. Il distingue profil privé et historique de service partagé, permissions demandées et vérifiées, sauvegarde workspace et backup natif Hermes. Son inventaire sourcé inclut une observation de métadonnées Hyacinth ; aucun service n'est changé.

Deux [exemples JSON fictifs](examples/) sont validés par `agent-contract.py`, hors ligne :

```sh
python3 ops/remote-workspace/agent-contract.py ops/remote-workspace/examples/pi-development.json ops/remote-workspace/examples/hermes-development.json
python3 tests/inventory/test-remote-workspace-agent-contract.py
```

Ce format d'étude n'est pas une seconde déclaration de flotte : les exemples JSON ne sont pas consommés directement. Le backend #862 projette les YAML `workspaces`/`workspace_ref` au travers de ce contrat avant convergence. Les anciens YAML `Agent/v1` restent compatibles. La projection seule retourne toujours `effects: []` et `certified: false`, sans lecture des profils déclarés ni démarrage d'un CLI ; les effets exigent les phases explicites du [module workspace](../../docs/reference/remote-workspace-runtime.md). #863 vérifiera le chargement réel du socle Pi, #882 les instances/canaux, #885 la livraison Hermes. Le backup natif Hermes et le backup workspace ont des périmètres distincts.

## Ancien prototype de workspace

`plan.py` conserve le contrat JSON expérimental précédent : chemins Git/API séparés, SSH sans agent et sources/exclusions de sauvegarde. Il demeure hors ligne et n'accepte pas directement les nouveaux YAML d'agents. Aucun apply générique n'en découle.

```sh
python3 tests/inventory/test-remote-workspace-plan.py
python3 tests/inventory/test-host-capabilities.py
```

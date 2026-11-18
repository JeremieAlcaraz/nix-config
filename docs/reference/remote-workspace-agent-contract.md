# Workspace distant : contrat optionnel Pi / Hermes

Issue : [infra#880](https://host.tailnet.example/jeremiealcaraz/infra/issues/880).
Ce contrat définit la sélection d'un moteur et les responsabilités de son
[intégration au workspace générique #862](remote-workspace-runtime.md). Les exemples
JSON restent vérifiables hors ligne et ne sont pas consommés directement par
`capabilities apply`. Le backend projette les YAML `workspaces`/`workspace_ref`
à travers ce contrat ; la projection seule n'active aucun agent.

## Choix et responsabilités

Un workspace est d'abord un checkout éditable, des accès autonomes et une sauvegarde.
Il peut exister sans agent. Pour un nouveau projet, la convention reste
`/srv/<projet>-dev/<projet>`. Un chemin historique se déclare `adoption: existing` :
cela n'autorise ni déplacement ni réinstallation. Le backend #862 prépare les
variantes `<projet>.<variante>` avec leurs propres checkout, sessions et contexte,
puis exige une activation TUIOS explicite.

| Propriétaire | Responsabilité |
|---|---|
| `hosts/<host>/inventory.yaml` | Identité, placement et workloads ; aucune seconde liste de machines |
| `capabilities.yaml` et `agents/*.yaml` | Demandes actives par host, choix de moteur et canaux ; présence déclarée ≠ conformité |
| `agents` | Socle Pi unique `base`, skills Hermes versionnés dans leur arborescence propre |
| `infra` | Runtime épinglé, compte, chemins, launcher et sessions, règles de backup et contrôles |
| Projet | Ressources métier `.pi/` pour Pi, contexte et contenu du checkout pour Hermes |
| Consommateur | Profil privé, sessions, modèle/provider, credentials et droits effectivement accordés |

Le schéma `Agent/v1` actuel reste inchangé : `engine` y vaut `pi` ou `hermes` ;
l'absence d'agent se représente par l'absence de déclaration locale selon
`assistance` (aucun agent ou accompagnement partagé), pas par un nouvel `engine: none`.
Le choix de moteur n'installe pas les deux runtimes et son retrait ne désinstalle rien.

## Inventaire sourcé et limites

| Surface | Faits retenus et source |
|---|---|
| Pi commun | [Contrat #866](pi-base-contract.md) : `base` unique, `.pi/` projet, confiance explicite, état privé hors artefact. [Installateur #867/#896](../../ops/pi/README.md) : pins dans `release.json`, profil de compte distinct du profil applicatif. |
| Pi Jasmine | [Launcher réel](../../hosts/jasmine/services/mimirelation-dev/launch.sh) : cwd explicite, `PI_CODING_AGENT_DIR`, `--session-dir`, contexte par variante ; [profil](../../hosts/jasmine/services/mimirelation-dev/settings.json) : pas de package base, extensions désactivées par le launcher. C'est une limite actuelle, pas une intégration du socle déjà certifiée. |
| Accès Jasmine | [Déclaration existante](../../hosts/jasmine/agents/mimirelation-agent.yaml) : clé Git du host, known_hosts et configuration API séparés, référence du credential commun. Le relais SSH Mac facultatif du launcher ne remplace pas la clé autonome. |
| Hermes source/état | [Unité versionnée](../../hosts/hyacinth/services/hermes-gateway/systemd/hermes-gateway.service) : Python du venv, `HERMES_HOME`, `WorkingDirectory`. [Cutover #842](../../hosts/hyacinth/services/hermes-gateway/upgrade/README.md) : release `83eef741bd07d5d39d5d5ecb4b9bba022c9544fb`, état mutable conservé. |
| Hermes skills/projets | [Runbook](../../hosts/hyacinth/runbook.md) : skills sous `/root/.hermes/skills` (`/root/.hermes` est le dépôt `hermes-config`, #903), projets sous `/root/c/workspaces`, clés distinctes pour skills et projets. La [déclaration d'agent](../../hosts/hyacinth/agents/hermes-agent.yaml) décrit le runner ; son checkout source n'est pas à convertir en projet applicatif. |
| Accès Hermes | [Script historique](../../hosts/hyacinth/scripts/configure-workspaces-git-access.sh) : clé workspace du host, accès de compte large. Son bootstrap/rotation/auth historique n'est pas à recopier comme mécanisme générique ; réutiliser les primitives revues d'accès dans #862/#879. |

**Observation distante du 16 novembre 2026, vers 10:00 UTC**, via `root@hyacinth`,
Python stdlib et `systemctl show` limité à ActiveState/SubState/FragmentPath :

- `hermes-gateway.service` : `active/running` ; cela ne prouve pas le provider ou les canaux.
- `/root/c/hermes-agent` est un lien vers
  `/root/c/hermes-agent.releases/83eef741bd07d5d39d5d5ecb4b9bba022c9544fb`.
- `/root/.hermes` existe, propriétaire UID 0, mode `0700` ;
  son lien `skills` résout vers `/root/c/agents/harness/hermes/skills` (remplacé le
  17 novembre 2026 par `/root/c/hermes-config/skills`, #902, puis devenu un vrai dossier suivi par Git dans `/root/.hermes`, #903).
- `/root/c/hermes-agent-source` et `/root/c/workspaces` existent, UID 0, mode `0755`.

Seules ces métadonnées ont été lues : aucun contenu config/auth/session, aucun
CLI Hermes lancé, aucune inférence ni mutation. Le premier essai sans utilisateur
explicite a échoué à résoudre le compte SSH ; l'observation ci-dessus utilise root.
Les anciens README décrivent encore la source synchronisée en place ; pour la
release en cours, le lien observé et le compte rendu #842 priment. #885 conserve
la généralisation de la livraison, de l'update et du retour arrière Hermes.

Références natives : [Pi CLI](https://pi.dev/docs/latest/cli),
[configuration](https://pi.dev/docs/latest/configuration) (documentation installée
consultée, contrat de compatibilité Pi **1.4.0** dans #866) ; documentation Hermes
`website/docs/reference/environment-variables.md`, `website/docs/user-guide/sessions.md`
et `website/docs/user-guide/features/context-files.md`,
lues par `git show` dans le dépôt frère `../hermes-agent` à l'objet exact
`83eef741bd07d5d39d5d5ecb4b9bba022c9544fb` (fork, pas une URL GitHub upstream supposée).
Les options du checkout Hermes local courant ne sont pas présumées disponibles
sur la release distante.

## CLI de développement et agent de service

| Sélection | Profil et sessions | Ressources | Démarrage / canaux |
|---|---|---|---|
| Aucun (`agent: null` dans les exemples) | Aucun état d'agent ; checkout conservé | Aucun runtime requis | Shell/outils du workspace ; aucun daemon |
| Pi, `development-cli` | `<root>/profile` via `PI_CODING_AGENT_DIR` ; `<root>/sessions` via `--session-dir` | `packages` du profil référence `/opt/infra/pi/current/base` ; `<checkout>/.pi/` selon confiance native | Launcher de développement sous TUIOS ; pas de service/canal implicite |
| Hermes, `development-cli` | `<root>/hermes-home` via `HERMES_HOME`, `state.db` et état natif | Skills Hermes versionnés ; contexte du checkout | CLI avec cwd explicite ; ne pas emprunter le HOME du gateway |
| Hermes, `existing-service` | HOME du service existant ; historique partagé par les workspaces de ce service | Skills du service existant | Référence `{host, unit: hermes-gateway.service}` seulement ; aucun second gateway, aucun start/restart |

Le cas Pi service/SDK dépend de son intégration applicative et de #882/#870 ;
le validateur le refuse ici plutôt que d'inventer une commande. TUIOS conserve le
terminal après déconnexion mais ne constitue pas une sauvegarde de conversation.
Les skills Hermes conservent leur sélection native ; ils ne reçoivent pas le package
Pi `base`. `project_context` dans la projection désigne le `AGENTS.md` demandé,
pas une preuve de chargement : Hermes privilégie notamment `.hermes.md` puis
`AGENTS.override.md` avant `AGENTS.md`, et charge `HERMES_HOME/SOUL.md` séparément.
La composition effective doit être vérifiée sur le runtime épinglé.

Une reprise doit viser la session native exacte, le cwd et le profil d'origine ;
changer de moteur ne convertit pas les conversations. Même lors d'une adoption,
le checkout et les chemins de sessions doivent être disjoints : ni égalité, ni
relation parent/enfant. Pour Hermes, `state.db`
fait partie du stockage natif : sauvegarder uniquement `sessions/` est insuffisant.

Un CLI Hermes privé est une **cible de conception**, pas une nouvelle installation
sur Hyacinth : sa configuration provider, son chargement de skills et ses effets
au premier lancement devront être certifiés en sandbox. Le validateur décrit les
chemins ; il ne crée aucun lien de skills et ne démarre aucun runtime.
Un service partagé ne promet pas d'isolation de sécurité entre projets. Des profils
séparés sous root isolent l'organisation des fichiers, pas les permissions OS.

## Accès, secrets et permissions

- Git utilise une clé du host avec `IdentityAgent=none`, `IdentitiesOnly=yes`,
  BatchMode et vérification stricte des host keys ; aucun agent SSH du Mac requis.
- La configuration API et la clé Git sont des chemins distincts hors checkout et
  profil. Les chemins d'accès sont aussi disjoints des profils des autres agents
  du même host, y compris le HOME externe d'un service. Un `known_hosts` système
  hors profils peut rester partagé. Les exemples contiennent seulement des
  chemins fictifs, jamais des valeurs.
- Le token commun `op://Personal/gitea-workspace` reste celui du contrat existant ;
  sa résolution/installation est une opération séparée. Une allowlist déclarative
  n'abaisse pas ses droits réels sur Gitea. Pas de nouvelle identité ou rotation ici.
- `requested_operations` décrit des besoins Git/issues ; `permissions_verified: false`
  reste explicite. Les actions métier et leurs permissions ne sont pas activées.
- Profil `0700`, fichiers de credentials `0600`, compte propriétaire et exclusions
  de backup doivent être vérifiés par les futurs modules. Aucune valeur de secret
  dans argv, projection, journal ou preuve ; pas de copie du profil Mac.
- Un canal demandé reste une demande. #882 vérifie le routage et un seul poller par
  bot avant activation ; référencer Hermes existant ne démarre pas un poller Pi.

## Sauvegardes et restauration

| Périmètre | Contenu et restauration |
|---|---|
| Workspace | Git complet et travail non committé, contexte et ressources projet ; dépendances/builds/bases applicatives et credentials exclus. Restaurer d'abord dans une zone d'examen. |
| Pi | Ajouter profil et sessions au backup workspace, exclure `auth.json`, `.env*`, clés privées ; rétablir les credentials séparément. [Config Jasmine actuelle](../../hosts/jasmine/services/mimirelation-dev/harmonize/config.json) et [procédure](../../hosts/jasmine/services/mimirelation-dev/harmonize/README.md). Reconstruire le runtime épinglé, puis reprendre la session native ; aucun daemon TUIOS restauré depuis les conversations. |
| Hermes | Contrat natif distinct pour son HOME : snapshots SQLite cohérents, sessions, mémoire, état gateway et configuration privée chiffrée ; skills/source restaurés via Git/release. [Procédure Hyacinth](../../hosts/hyacinth/services/hermes-gateway/backup/README.md). Le backup workspace générique ne doit pas copier les DB actives ni appliquer ses exclusions de secrets au backup natif. |

Le contrat historique Hyacinth liste quatre DB, alors que #842 signale aussi
`runs_idempotency.db` et `shared-state.db`. Leur couverture et la restauration
complète restent à vérifier dans le chantier de backup/livraison ; #880 ne certifie
pas rétroactivement ces bases. Une référence `runtime_contract` est donc obligatoire
pour Hermes, mais sa présence ne prouve ni snapshot ni restore. Aucun prune, timer
ou remplacement de données n'est déclenché par ce contrat.

## Exemples et validation hors ligne

Les deux exemples [Pi](../../ops/remote-workspace/examples/pi-development.json) et
[Hermes](../../ops/remote-workspace/examples/hermes-development.json) utilisent le
même host fictif pour éprouver la séparation de deux projets. Les références
`hosts/fixture-host/...` sont volontairement fictives, pas des contrats certifiés.

```sh
python3 ops/remote-workspace/agent-contract.py \
  ops/remote-workspace/examples/pi-development.json \
  ops/remote-workspace/examples/hermes-development.json
python3 tests/inventory/test-remote-workspace-agent-contract.py
```

Le format d'étude `contract_version: 1` est fermé par le validateur stdlib
[`agent-contract.py`](../../ops/remote-workspace/agent-contract.py). Aucun nouveau
schéma Agent/v1 ni moteur d'installation : il contrôle les exemples, calcule les
chemins et expose `effects: []`, `certified: false` et les preuves non vérifiées.
Il ne lit aucun chemin déclaré et ne génère pas de shell/argv. Le cas sans agent
et la référence au service partagé sont couverts par les fixtures. Les collisions
de racines/profils sur le même host sont refusées ; deux workspaces peuvent partager
le même service seulement avec le même HOME, exécutable, skills et contrat de backup.
Cette cohérence est contrôlée par identité `(host, unit)`, même si les HOME déclarés
sont disjoints ; les collisions de profils restent contrôlées séparément.
Ce contrôle lexical ne certifie pas les symlinks ou permissions d'un host réel.

## Plan d'intégration et preuves attendues

1. **#861 / #862** : réutiliser ce contrat dans les modules workspace, Git/API,
   sauvegarde et TUIOS ; dériver les plans des YAML actifs et de l'inventaire, sans
   ajouter un second registre. Le prototype `plan.py` reste inchangé ; ses chemins
   et exclusions sont des sources à réutiliser, pas un launcher multi-agent livré.
2. **#863** : appliquer le socle Pi unique au workspace de l'epic, vérifier son
   chargement effectif, cwd/sessions, collisions, confiance et allowlist, après
   #862 et vérification de #866/#867. Aucun socle Hermes à imposer ; pas
   d'extension automatique du scope ni de dépendance native créée.
3. **#896** : réutiliser observation, refus sur unknown/conflit, verrous et journal.
   Pi installé pour le compte ne prouve pas le chargement du socle dans un profil
   applicatif. Adapter les launchers existants après revue, pas retirer leurs flags
   de désactivation en bloc.
4. **#882 Jasmine** : prouver instances et sessions, ressources réellement chargées,
   autorisations métier et canal choisi. **#897 Calendula** : certifier l'assemblage,
   seconde application sans changements, update et reprise après prérequis vérifiés.
5. **#885 Hermes / #886 Aster**, séparés : préserver sources, historique, gateway et
   contraintes Android. **#878** : propagation graduelle après pilotes.

Avant activation, vérifier en sandbox le runtime épinglé, le cwd/profil, les
ressources effectivement chargées et les collisions, la confiance du projet,
les droits négatifs et la reprise de conversation. Puis, sur le pilote autorisé,
prouver Git/API autonomes, snapshot + restauration isolée, absence de double
poller et préservation des services. Les fixtures #880 ne prouvent aucune de ces
intégrations réelles et ne justifient pas la clôture des autres issues.

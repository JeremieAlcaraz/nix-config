# Convergence idempotente des capacités par host

Spécification de [infra#888](https://host.tailnet.example/jeremiealcaraz/infra/issues/888). **Ce document définit la cible à implémenter ; il n'ajoute aucune commande, aucun champ YAML actif ni installation distante.** Le [contrat opératoire actuel](../../ops/remote-workspace/README.md) fait foi pour les commandes déjà disponibles.

L'objectif : déclarer les capacités souhaitées dans le dossier d'un host, lancer une application ciblée, puis pouvoir la relancer sans réinstaller, réécrire ou redémarrer ce qui est conforme. L'existant doit pouvoir être adopté. Le résultat attendu est un plan des différences vérifiées, pas une liste de scripts exécutés systématiquement.

## 1. Responsabilités et sources de vérité

| Source | Responsabilité |
| --- | --- |
| `hosts/<host>/inventory.yaml` | Identité, OS, état de vie, workloads et placement ; aucun nouvel inventaire parallèle. |
| `hosts/<host>/capabilities.yaml` | Capacités locales demandées, assistance et indécisions. |
| `hosts/<host>/agents/<nom>.yaml` | Agent exécuté ici, workspace, canaux et connexions. Le dossier reste facultatif. |
| Catalogue partagé et pins existants | Modules disponibles, compatibilité, prérequis techniques, versions exactes et empreintes des artefacts. |
| État observé sur le host | Fichiers, propriétaires, versions, intégrité, services et santé effectivement constatés. |
| Journal d'application | Explication des opérations et résultats ; il ne remplace jamais une nouvelle observation. |

Un **module d'installation** est du code partagé qui sait observer et gérer une capacité ; le catalogue actuel utilise le mot `adapter`. L'utilisateur demande `tuios`, pas un nom de module ou une commande shell. Le programme choisit l'implémentation compatible. Les mécanismes restent sous `ops/` ; les configurations propres à une application restent sous `hosts/<host>/services/<workload>/`.

On étend le moteur Python existant et on raccorde les installateurs existants. Cette spécification ne demande ni un nouveau framework général de configuration, ni un outil par host. Une dépendance nouvelle ne sera ajoutée que si le besoin d'implémentation le justifie.

### Ce qui existe déjà

- [`fleet.py`](../../ops/remote-workspace/fleet.py) valide les déclarations, rend le plan hors ligne et la matrice. Son plan classe actuellement les capacités en `supported`/`blocked` ; il ne calcule pas un écart live.
- [`observe.py`](../../ops/remote-workspace/observe.py) observe principalement des présences et retourne `certified: false`. Un fichier présent ne prouve ni ses droits d'accès, ni sa version, ni sa conformité.
- [`ops/pi/manage.py`](../../ops/pi/manage.py) construit/transmet la release épinglée. [`remote.py`](../../ops/pi/remote.py) verrouille, vérifie l'intégrité d'une release existante, prépare celle qui manque et configure les comptes sans redémarrer un agent.
- La réexécution de Pi peut déjà ne rien changer sur la cible. Son contrôleur prépare néanmoins un bundle d'apply ; cela ne fournit pas encore le futur chemin global sans transfert d'artefact lorsque tout est conforme.
- Les schémas actuels refusent les champs inconnus et les intégrations métier actives non disponibles. Les valeurs `null`/`pending` sont des manques explicites, pas des valeurs à deviner.

## 2. Contrat d'un module et du moteur

Interface conceptuelle, **non livrée comme API** :

```python
observe(target, desired) -> Observation
plan(desired, observation) -> ResourcePlan
apply(target, approved_changes) -> ApplyResult
verify(target, desired) -> Verification
```

Le moteur gère validation, résolution des valeurs communes, sélection du module, transport, ordre des prérequis, verrou, plan, journal et agrégation. Le module connaît les ressources qu'il gère et les observations qui prouvent leur conformité. Il ne télécharge rien et n'écrit aucun fichier géré dans `observe`, `plan` ou `verify`.

Pour chaque ressource, le contrat précise : identifiant stable, propriétaire logique, état voulu normalisé, lecture bornée de l'état réel, préconditions, changements exacts, effets sur les services, vérification et éventuel retour arrière de code. Chaque résultat distingue `unchanged`, `changed`, `blocked`, `failed` et `unknown` ; `partial` décrit une application dont certaines opérations sont confirmées et d'autres non.

Les ressources d'un module incluent les composants nécessaires, pas seulement le binaire principal. Par exemple Pi référence Node et le socle existants ; TUIOS distingue daemon, configuration et outils facultatifs ; Telegram distingue package, identité de service, configuration, état persistant et processus de réception.

### Données minimales du protocole futur

Le protocole de convergence sera versionné indépendamment des schémas de déclaration. Les noms ci-dessous fixent les informations à exposer ; le schéma fermé correspondant sera livré par L1, pas ajouté implicitement au format de sortie actuel.

| Objet | Informations requises |
| --- | --- |
| `Observation` | Identité cible vérifiée, date/portée de lecture, identifiant de ressource, état observé ou code d'erreur borné, attributs non sensibles et limites de preuve. |
| `ResourcePlan` | Identifiant stable `host/capacité/ressource`, module et révision, état voulu normalisé, prérequis, préconditions observées, décision et changements exacts. |
| Opération | Identifiant lié au plan, type fermé (`install`, `configure`, `adopt`, `activate`), ressource touchée, avant/après non sensibles, effet sur service et retour arrière disponible ou non. La commande concrète appartient au module, jamais au YAML. |
| Plan global | Version de protocole, cible/périmètre, empreinte, ressources ordonnées, blocages, effets et politique d'activation ; résumé des changements et des étapes conformes. |
| `ApplyResult` / journal | Identifiant de l'exécution et empreinte, opérations démarrées/confirmées, résultat par ressource, vérifications, blocage ou étape inconnue et consigne de réconciliation. |
| `Verification` | Attendu et constaté non sensibles, succès/échec/inconnu, distinction installé/chargé/sain, périmètre et références de preuves. |

Un identifiant d'opération facilite la réconciliation mais ne garantit pas à lui seul l'unicité d'un effet distant. Les références de credentials et révisions de matérialisation peuvent être citées ; jamais la valeur ni son hash public. Un résumé `changed: 0` n'est valide qu'après observation/vérification complète du périmètre demandé.

### Valeurs communes et exceptions

1. Le catalogue définit les capacités et la compatibilité ; les pins de release existants restent propriétaires de leurs versions. La version Pi vient de [`ops/pi/release.json`](../../ops/pi/release.json), jamais d'une seconde copie dans chaque host.
2. Les chemins conventionnels, réglages de service et exclusions de backup communs seront rendus par des profils partagés versionnés. Le futur schéma doit définir leurs références, priorité des surcharges et migration avant de les accepter.
3. Les fichiers du host ne portent que son choix et les exceptions nécessaires : identité, dépôt/chemin, références de credentials, contrat de backup, connexions et paramètres de l'agent.
4. Les valeurs calculables peuvent être dérivées et affichées dans le plan. Un compte, droit, credential, bot, modèle ou dépôt inconnu ne doit jamais être inventé pour compléter un plan.

Les futurs champs de profils, activation et intégrations exigent une évolution explicite des schémas, des fixtures et du validateur. Les exemples de ce document utilisent uniquement les déclarations v1 déjà acceptées.

## 3. Plan hors ligne, observation et décision

Conserver `just capabilities plan <host>` comme analyse hors ligne. Ajouter, lors de l'implémentation, un mode explicite de **plan observé** à cette interface : il contacte uniquement le host ciblé et effectue les contrôles en lecture seule autorisés. Sa syntaxe finale et son protocole de sortie seront testés avant publication dans le README.

| État observé | Décision |
| --- | --- |
| Conforme : version, configuration, intégrité et métadonnées requises correctes | Zéro changement. |
| Absent avec observation réussie | Créer ou installer la ressource demandée. |
| Version différente | Préparer une transition vers le pin déclaré, avec impact explicite. Aucun upgrade vers « latest ». |
| Configuration ou permissions différentes | Corriger uniquement les ressources et attributs sous gestion, si cette correction est autorisée. |
| Existant conforme hors gestion | Proposer une adoption ; enregistrer sa propriété sans réinstaller ni changer son fonctionnement. |
| Conflit : lanceur tiers, chemin ambigu, checkout incompatible, ressources partagées non identifiées | Bloquer avec motif et procédure de résolution ; ne pas écraser. |
| Inconnu : transport, droit ou contrôle indisponible | Ne pas assimiler à une absence ; bloquer la modification correspondante. |
| OS ou module non pris en charge, configuration incomplète | Bloquer avant application ; énumérer les informations manquantes. |

La conformité est multidimensionnelle : **installé**, **configuré**, **activé**, **chargé par le processus courant**, **sain** et **restauration certifiée** sont des faits distincts. Un processus encore sur une ancienne release ne devient pas à jour parce que le lien `current` a changé. Une certification de restauration indique date, périmètre et preuve ; un backup récent ne la remplace pas.

Les contrôles fonctionnels sont bornés et sans mutation métier : lecture Git autorisée sans agent du Mac, identité/API de lecture, disponibilité d'un endpoint de santé. La création/suppression de branches de test, les messages Telegram et une restauration réelle ne font pas partie d'un check périodique implicite.

## 4. Définition vérifiable de l'idempotence

À intention identique et état conforme, une deuxième application doit donner `changed: 0` :

- aucune installation, aucun téléchargement ou transfert de release, aucun `npm ci`, build ou mise à jour de paquets ;
- aucune réécriture des fichiers gérés, changement de propriétaire/mode, rotation de clé ou modification de lien ;
- aucun redémarrage, `daemon-reload` ou lancement d'une seconde session/processus inutile ;
- aucune modification du checkout, de ses branches, de son index ou de ses fichiers non committés.

Des observations, contrôles de santé en lecture seule, métadonnées éphémères de verrou et journaux bornés sont permis. Les fichiers applicatifs, de configuration et les artefacts doivent rester identiques, y compris leurs dates de modification. Un besoin de reconfirmation de credential ne déclenche pas une réinjection automatique.

Comparer les octets et attributs attendus avant une écriture atomique. Pour les configurations structurées partagées, modifier uniquement les clés sous gestion en conservant les autres. Vérifier les versions et l'intégrité selon le contrat du composant ; la présence d'un fichier, une version imprimée seule ou un vieux reçu ne suffisent pas.

Un drift détecté n'est pas forcément réparable automatiquement : une release Pi altérée est aujourd'hui refusée par son installateur. Le module doit conserver ce refus et proposer une résolution, plutôt que réinstaller silencieusement au même emplacement.

## 5. Propriété, adoption et préservation

L'adoption décrit les chemins, fichiers et attributs déjà présents dont le moteur peut prendre la responsabilité. Elle relève de l'apply explicite, après observation, et peut écrire une première trace de propriété ; les applications et leur contenu restent intacts. La seconde adoption identique est sans changement.

Un registre futur sur la cible, par exemple sous `/var/lib/infra/host-capabilities/`, pourra stocker propriétaire logique, révision de contrat et résultats bornés. Ce chemin est proposé, non installé. Il ne contient ni credentials, ni données métier, ni copie des sessions ; sa perte doit permettre de réobserver puis adopter sans réinstallation forcée.

- Un checkout existant doit avoir le dépôt attendu et une propriété claire. On n'applique aucun `reset --hard`, `clean`, `pull`, changement de branche ou synchronisation Mutagen implicite. Un checkout correct avec modifications locales peut être adopté en conservant ces modifications.
- Un changement de dépôt, de chemin, de source de code ou de propriétaire est une migration explicite, pas une convergence banale. Les liens et worktrees Git sont inspectés avant toute décision.
- Sessions, profils, jobs, runs, données et secrets ne sont pas des sorties reproductibles d'installation et ne sont jamais remplacés par un rendu de configuration.
- L'absence d'une capacité dans le YAML n'ordonne pas sa suppression. Le retrait doit avoir un contrat distinct, avec recherche des consommateurs et plan explicite.
- Les fichiers partagés, identités et ports ont un propriétaire unique ; une collision bloque le plan. Aucun fichier vide ou répertoire `agents/` n'est requis sans usage.

## 6. Application, activation et incidents

Le graphe des prérequis d'installation est construit à partir des ressources/modules, validé sans cycle et trié avant application. Par exemple : transport accessible → Git et credentials → workspace → configuration de l'agent ; runtime et TUIOS peuvent être préparés séparément ; backup dépend du workspace. Les liens applicatifs d'inventaire conservent leurs propres cycles éventuels : ils ne déterminent pas cet ordre.

**SSH est une condition d'entrée.** Une machine inaccessible ne peut pas réparer sa propre connexion par ce transport. Le bootstrap machine/réseau et les politiques Tailscale restent dans les flux existants. Aucun démarrage implicite d'un host arrêté ; aucune commande Tailscale ad hoc sur Poppy.

Parcours d'apply prévu :

1. Résoudre le host, les déclarations et les prérequis ; refuser les états indécis, les modules incompatibles, références manquantes et conflits connus avant toute mutation du périmètre sélectionné.
2. Produire un plan observé : ressources, opérations, effets, préconditions et empreinte. Le périmètre complet demandé doit être exécutable ; une application partielle nécessite une sélection explicite dont les prérequis sont conformes ou inclus.
3. Lier l'empreinte aux déclarations pertinentes de la cible, références partagées utilisées, pins, code des modules et préconditions observées non sensibles. Ne pas invalider une cible pour une édition documentaire sans rapport. Ne jamais inclure valeur ou empreinte brute de secret dans un plan public.
4. Sur apply autorisé, acquérir un verrou exclusif par host qui couvre tous les points d'entrée concernés, y compris les anciens installateurs. Définir une seule hiérarchie de verrous pour éviter l'interblocage avec leur verrou local. Relire l'état et refuser un plan périmé avant mutation ; ne pas se contenter d'un verrou sur le poste de contrôle.
5. Appliquer les changements exacts dans l'ordre, vérifier chacun et journaliser les effets confirmés. Si un module tombe en échec, arrêter les suivants ; conserver les succès déjà prouvés et signaler `partial`. Il n'existe pas de transaction atomique globale de machine.
6. Vérifier le résultat final et distinguer les processus actifs des fichiers préparés. Une modification de configuration peut entraîner un redémarrage uniquement du service concerné si la politique d'activation explicite l'autorise et si les sessions permettent cette transition.

Déclarer une capacité doit permettre d'en préparer tous les prérequis connus. **Installation et activation sont deux états gérés par le même parcours**, avec effets visibles : la déclaration et la politique d'activation définiront si l'apply prépare seulement ou met aussi en service. Le mécanisme ne doit pas imposer une nouvelle question pour chaque sous-étape déjà autorisée. Sans décision d'activation ou avec conversation active protégée, la préparation peut rester prête à activer ; le rapport doit le dire.

Après perte réseau ou timeout, résultat `unknown` : relire le journal et l'état, réconcilier, puis préparer un nouveau plan pour les écarts prouvés. Aucun rejeu automatique d'une écriture dont le résultat reste inconnu. Le retour arrière de code utilise les anciennes releases vérifiées, selon le module ; il ne restaure jamais implicitement une base ou un workspace. Les effets irréversibles doivent être annoncés et traités séparément.

## 7. Couverture et preuves à construire

| Capacité | Entrées nécessaires | Réutilisation et manque actuel | Preuves attendues |
| --- | --- | --- | --- |
| Accès distant | Host actif, transport, compte et identité approuvés | Transport actuel et flux de bootstrap host ; pas de réparation réseau générique | Host attendu, SSH non interactif, politique de clé et absence de forwarding. |
| Git | Dépôt, identité SSH dédiée, hôte connu, droits serveur | Accès Jasmine/Hyacinth ; généraliser leur préparation et adoption | Git présent, origine correcte, lecture autorisée sans agent du Mac ; écriture seulement par preuve séparée. |
| Workspace | Service, dépôt, chemins, identité, politique de source | Prototype `plan.py`, layout et lanceurs Jasmine ; rendre gestion/adoption génériques | Checkout et worktrees identifiés, état local préservé, sessions/profil durables. |
| API Gitea | Référence commune d'item, destination privée, consommateur | Contrôleur pilote Jasmine ; généraliser la matérialisation sans rotation | Propriétaire/mode, identité Bot et accès de lecture ; droits effectifs du serveur distingués du YAML. |
| Backup workspace | Sources, exclusions, référence Restic, état, politique et timer | Moteur de backup Jasmine et configuration harmonisée ; contrat partagé manquant | Configuration/timer conformes, dernier résultat ; restauration isolée certifiée séparément, sans prune implicite. |
| Pi | Pin runtime/Node/socle, compte et ressources | `ops/pi` disponible ; observation et dispatch global à raccorder | Intégrité release/lanceur, version, settings et chargement en profil temporaire ; version du processus actif séparée. |
| Hermes | Source/release, profils, identité et activation | Procédures Hyacinth #885 ; ne pas assimiler leur apply à celui de Pi | Source et patches conservés, release vérifiée, état du gateway réellement observé. |
| TUIOS | Version/pin daemon, identité, configuration et sessions | Pilotes Jasmine/Aster ; `tuios-tools` ne fournit que des outils complémentaires | Daemon/binaire/config conformes ; sessions existantes conservées et absence de redémarrage inutile. |
| Telegram | Bot, allowlist, mode validé, modèle, profil et état persistant | Package existant, Anemone et #882 ; raccordement au contrat d'instances | Un seul poller par bot, service/profil attendus, santé ; échange réel propriétaire séparément préparé. |
| Métier | Vrai host/service, intégration disponible, credential et opérations | Réutiliser les assistants applicatifs ; les connexions sont encore `pending` | Outils effectivement chargés et droits appliqués par le backend ; pas de mutation de données pour un healthcheck. |

Les valeurs de secrets restent dans les flux 1Password/SOPS existants, matérialisées hors checkout avec droits minimaux. Leur présence, leur disponibilité pour le bon consommateur et leurs droits serveur sont trois contrôles distincts. Les références `op://` sont des références d'item ; le consommateur et le champ doivent être définis par leur contrat, pas devinés. Aucun secret dans logs, argv ou empreintes publiques ; pas de rotation pour rendre une application idempotente.

Debian/Ubuntu est le premier backend. NixOS utilise Magnolia et le flux cache-first existant ; aucune évaluation Nix sur Marigold. Android/Orchid reste non pris en charge tant qu'un backend n'est pas étudié. Les choix Matrix/infra, Freesia et Orchid ne sont pas résolus par ce document.

## 8. Exemples v1 et parcours attendus

Les deux blocs suivants sont des copies de déclarations actuelles, validables avec le schéma v1. Ils illustrent les entrées ; ils ne prétendent pas que les valeurs manquantes sont installables.

### Calendula : préparer un nouveau workspace

Source : [`mimiremind-agent.yaml`](../../hosts/calendula/agents/mimiremind-agent.yaml). Les capacités du host sont dans [`capabilities.yaml`](../../hosts/calendula/capabilities.yaml).

```yaml
api_version: infra.jeremiealcaraz.com/agent/v1
kind: Agent
name: mimiremind-agent
engine: pi
channels:
  tuios: requested
  telegram: requested
business_actions: requested
workspace:
  service: calendula/mimiremind
  root: /srv/mimiremind-dev
  checkout: /srv/mimiremind-dev/mimiremind
  origin: gitea@host.tailnet.example:jeremiealcaraz/mimiremind.git
  ssh_key: null
  known_hosts: null
  api_config: null
  api_credential: op://Personal/gitea-workspace
  backup_contract: null
  state: pending
connections:
  - kind: service
    target: calendula/mimiremind
    purpose: Actions applicatives demandées ; opérations et intégration à préciser.
    integration: null
    state: pending
    credential_ref: null
    permissions: []
    evidence:
      - hosts/calendula/services/mimiremind/README.md
```

Pour rendre ce parcours exécutable, le plan doit résoudre explicitement identité/accès Git, matérialisation API, profil et destination de backup, versions TUIOS, paramètres/credentials du modèle et de Telegram, puis une intégration MimiRemind avec opérations autorisées. Les chemins conventionnels peuvent être dérivés ; aucun credential ou droit serveur ne peut l'être. Les futurs champs passent d'abord par les schémas et leurs tests.

L'application et la base restent sous `/opt/reminderd`, conformément à la [`release`](../../hosts/calendula/services/mimiremind/release.json). Le workspace `/srv/mimiremind-dev/mimiremind` est distinct : le créer ne déploie pas l'application. L'agent peut faire du code et du métier sans dupliquer l'assistant existant ; l'intégration réelle doit le démontrer.

Parcours complet visé : plan observé et manques → configuration complétée → préparation Git/workspace/runtime/TUIOS/backup → vérifications → activation des canaux selon la politique validée → second apply à zéro changement. La restauration isolée et le test d'échange Telegram sont des preuves distinctes à préparer, pas des mutations cachées dans chaque apply.

### Jasmine : adopter sans réinstaller

Source : [`mimirelation-agent.yaml`](../../hosts/jasmine/agents/mimirelation-agent.yaml).

```yaml
api_version: infra.jeremiealcaraz.com/agent/v1
kind: Agent
name: mimirelation-agent
engine: pi
executables:
  pi: /opt/infra/mimirelation-dev/node_modules/.bin/pi
  tuios: /root/.local/bin/tuios
channels:
  tuios: requested
  telegram: requested
business_actions: requested
workspace:
  service: jasmine/mimirelation
  root: /srv/mimirelation-dev
  checkout: /srv/mimirelation-dev/mimirelation
  origin: gitea@host.tailnet.example:jeremiealcaraz/mimirelation.git
  ssh_key: /var/lib/mimirelation-gitea/mimirelation-ed25519
  known_hosts: /root/.ssh/known_hosts
  api_config: /var/lib/mimirelation-gitea/tea.json
  api_credential: op://Personal/gitea-workspace
  backup_contract: hosts/jasmine/services/mimirelation-dev/harmonize/README.md
  state: adopt-existing
connections:
  - kind: service
    target: jasmine/mimirelation
    purpose: Actions applicatives demandées ; opérations et intégration à préciser.
    integration: null
    state: pending
    credential_ref: null
    permissions: []
    evidence:
      - hosts/jasmine/services/mimirelation/README.md
```

`adopt-existing` est une intention, pas la preuve d'une conformité globale. Le plan inspecte les chemins déclarés, la provenance/version de Pi et TUIOS, les origines Git, les worktrees, les settings effectivement utilisés et les propriétaires. Le Pi du workspace n'est pas automatiquement celui de `/opt/infra/pi` : une différence doit rester visible et toute convergence de runtime requiert un plan de migration.

La [configuration harmonisée de backup](../../hosts/jasmine/services/mimirelation-dev/harmonize/config.json) couvre le checkout canonique, la variante `mimirelation.pi-engine`, les sessions et le profil. Le fichier historique `backup/config.json` décrit d'anciens chemins : ne pas le copier au seul motif qu'il s'appelle config. Vérifier la configuration et le timer réellement utilisés ; conserver les exclusions de credentials et données applicatives.

Résultat visé : adoption des seules ressources conformes sans déplacement, modification du checkout ou redémarrage de TUIOS. Telegram et les connexions métier peuvent rester bloqués tant que #882 et les intégrations ne sont pas prêts. Le plan ne transforme pas l'adoption du workspace en autorisation de les activer. Préserver également les profils et conversations ; une modification d'agent n'entraîne pas de livraison MimiRelation.

## 9. Plan de tests de l'implémentation

Les mocks valident la logique et les erreurs. Les mesures de fichiers, processus et services dans des fixtures vérifient les effets. Une certification runtime exige ensuite un environnement isolé autorisé ; aucun résultat réel n'est revendiqué par cette spécification.

| Scénario | Assertion attendue |
| --- | --- |
| Installation initiale | Préconditions vérifiées, ressources nécessaires créées, versions/intégrité et santé confirmées. |
| Deuxième apply identique | Zéro appel d'installation/transfert, fichiers et mtimes inchangés, même PID/compteur de redémarrages des services, aucun second poller/session. |
| Modification d'un réglage | Seule la ressource concernée change ; seuls les effets déclarés sur son service sont permis. |
| Version épinglée différente | Seule la release affectée est préparée ; précédente conservée ; installation et version chargée distinctes. |
| Drift manuel | Écart détecté malgré un ancien reçu ; configuration gérée corrigée selon contrat, release altérée ou fichier hors gestion refusé. |
| Adoption | Existant conforme conservé octet pour octet ; trace de propriété initiale seulement, seconde adoption sans écriture. |
| Checkout modifié ou mauvais dépôt | Modifications locales préservées ; mauvais dépôt/chemin/migration bloque sans reset ni synchronisation. |
| Observation impossible | Pas d'installation sur simple timeout, permission refusée ou binaire illisible ; erreur distincte d'une absence. |
| Plan périmé ou exécutions concurrentes | Relecture sous verrou, un seul écrivain ; anciens points d'entrée ne contournent pas le verrou commun. |
| Interruption avant/après écriture | Journal et état réconciliés ; aucun replay d'une opération inconnue, succès précédents conservés, erreurs partielles explicites. |
| Secret manquant ou accès excessif | Application bloquée avant activation ; aucune valeur dans sorties/journal/argv, droits réellement contrôlés côté service. |
| Agent actif ou bot déjà consommé | Préparation possible selon périmètre ; bascule protégée, aucun deuxième poller ni interruption silencieuse. |
| Host sans agent ou non compatible | Capacités indépendantes possibles, aucun `agents/` fabriqué ; NixOS/Android et host arrêté refusés par le backend Linux générique. |
| Retrait d'une demande | Aucun uninstall, suppression de données ou révocation implicite. |

## 10. Lots d'implémentation proposés

Ces lignes sont des **propositions de futures issues**, pas des issues créées, des dépendances Gitea natives ou une nouvelle epic. Le découpage doit être validé avant publication ; #888 est livré quand ce contrat et ce parcours sont relus, pas lorsque les installations ci-dessous sont terminées.

| Lot | Livrable et test d'acceptation | Dépendances techniques / articulation |
| --- | --- | --- |
| L1 — Moteur de convergence observée | Contrat des ressources, plan observé, verrou commun, journal et premier module Pi ; second apply sans transfert ni changement. | Étendre `ops/remote-workspace` et `ops/pi`, coordonner #878 ; conserver les commandes actuelles. |
| L2 — Accès et workspace | Modules SSH/Git/API et adoption/création de checkout ; accès autonome, checkout modifié préservé, credentials privés. | L1 ; reprendre #862 et les preuves de #879, sans doubler leur travail. |
| L3 — Sessions et sauvegarde | Module daemon TUIOS distinct de ses outils, profil workspace/Restic, timers sans réécriture ; adoption Jasmine et protocole de restauration isolée. | L1/L2 et pins TUIOS vérifiés ; pas de bascule active implicite. |
| L4 — Instances et canaux | Identité/profil/modèle/ressources, activation selon politique, Telegram ; agent actif protégé et un poller par bot. | Réutiliser #882 et #880 ; L1 et prérequis nécessaires de L2/L3. Le mode Telegram n'est pas décidé ici. |
| L5 — Intégration MimiRemind et pilote complet | Première connexion métier réellement bornée, parcours Calendula complet et deuxième application sans changement. | L2/L3/L4 et API/outils applicatifs vérifiés ; aucune mutation métier de test implicite. |
| L6 — Backends et adoption progressive | Raccordement Hermes à #885, NixOS via Magnolia, puis adoption des hosts inscrits avec compte rendu individuel. | Modules prêts et choix propres à chaque host ; Orchid et placements partagés restent en attente. |

L1 ouvre le chemin exécutable ; L2/L3 rendent le workspace durable ; L4/L5 donnent le parcours agent complet. Les lots peuvent être redécoupés si un contrat applicatif exige une tâche séparée. Chaque livraison fournit ses propres tests et preuves ; aucun lot « apply toute la flotte » n'est demandé.

## 11. Parcours opérateur à livrer et critères de fin

À terme, un opérateur doit pouvoir : déclarer les choix dans `hosts/<host>/`, valider hors ligne, consulter le plan observé et ses manques, autoriser l'apply ciblé avec sa politique d'activation, vérifier le rapport puis relancer et obtenir zéro changement. L'affichage conserve côte à côte cible et preuves d'installation ; la [matrice unique](agents-by-host.md) n'est pas remplacée par un second registre manuel.

Les états incomplets, conflits ou preuves manquantes sont visibles. Une interruption renvoie vers la réconciliation, un retrait vers une procédure distincte. Les commandes futures et les sorties stables seront ajoutées au contrat opératoire quand elles existeront ; le `plan` actuel ne doit pas être présenté comme un plan live.

Pour la livraison documentaire de #888 : exemples v1 synchronisés avec leurs sources et validés, références locales existantes, tableaux cohérents, tests actuels du contrat et invariants hors ligne passants. Les scénarios runtime de la section 9 constituent des critères des futures implémentations, pas des tests déjà exécutés.

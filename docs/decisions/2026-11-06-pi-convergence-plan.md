# Décision — plan de convergence Pi

Décisions du 6 novembre 2026, après l'[audit #865](../history/audits/2026-11-06-pi-installations.md) et la réparation Node de Buttercup. L'utilisateur a autorisé la synchronisation du contrat et des issues, le découpage de #868 et la publication ciblée. Révision des issues vérifiée et lot de découpage terminé le 6 novembre 2026 à 10:50:45 UTC : #870 et #871 créées, parentés/liens retour relus, numéros reportés dans les sources. Les quatre sources Factory de ce plan sont explicitement versionnées malgré l'ignore global de `_factory/` ; le présent document explique les décisions et l'ordre de travail.

## Point de départ

La cible reste un seul socle `base`, possédé par `agents`, complété par les ressources `.pi` des projets ; `infra` installe les runtimes. Pi **1.4.0** est la cible du CLI et des bibliothèques SDK. Chaque application garde ses dépendances et son état privés.

Buttercup utilise désormais Node **22.23.4**. Cette réparation est terminée ; elle n'est ni un portage SDK ni un pilote du socle. L'audit #865 a depuis été explicitement accepté et fermé. #866 est reprise pour compléter la composition configurable et inclure le package Gitea commun.

## Ce qui bloque aujourd'hui le chargement commun

« Lanceur » désigne le script ou le code qui choisit les options de démarrage de Pi.

- Aster : `hosts/aster/services/pi-dev-pilot/launch.sh` passe `--no-skills --no-extensions --no-prompt-templates --no-themes`. Un skill commun ou projet ne sera pas découvert automatiquement tant que cette désactivation reste active.
- Jasmine : `hosts/jasmine/services/mimirelation-dev/launch.sh` passe `--no-extensions --no-prompt-templates --no-themes`, mais pas `--no-skills`. Les skills peuvent être chargés ; les extensions communes/projet sont désactivées.
- MimiFit Telegram : le chargeur `agents/harness/pi/packages/pi-telegram-channel/src/isolated/resource-loader.ts` ne garde que les skills des racines projet et chemins additionnels autorisés. Un skill de `base` situé ailleurs est filtré. C'est du code d'intégration SDK, pas un script shell.
- MimiFit Web : `mimifit/apps/assistants/pi-web/src/providers/pi.ts` donne au SDK le cwd `agentDir/web-cwd`. Le `.pi` du dépôt produit ne se déduit donc pas du seul cwd systemd ; les ressources requises doivent être référencées explicitement.

Ces restrictions ont un rôle d'isolation. Leur adaptation doit autoriser les ressources prévues par le contrat sans introduire d'autres outils dans les assistants métier. Retirer toutes les options `--no-*` ne constitue pas une solution générale.

## Suivi accepté avant implémentation

Les corps d'issues ont été relus dans Gitea pendant cette revue. #861 est également corrigée sur sa seule description du socle, pour que la parenté conservée de #863 ne perpétue pas le modèle à niveaux.

| Issue | Périmètre retenu |
|---|---|
| #864, epic | Remplacer les exceptions SDK possibles par l'obligation d'aligner CLI et SDK sur 1.4.0 ; actualiser les constats à partir du rapport daté. |
| #863, workspace distant | Remplacer la définition de profils à niveaux par l'utilisation du contrat unique de #866. Gitea est désormais fourni par le socle commun selon la décision complémentaire de #866 ; garder credentials et accès bornés au consommateur. Conserver le navigateur dans le projet et la parenté #861 ; aucun déploiement/clôture induit. |
| #866, contrat | Tester explicitement le même `base` avec deux projets en CLI et via un chargeur SDK ; vérifier le contenu effectivement visible, trust, collisions et allowlists. Produire le socle configurable dans `resources.json` (skills complets, extensions fichier/dossier, packages Pi), inclure `pi-gitea` partout avec ses fichiers associés et dépendances verrouillées, et conserver l'exemple projet. Ne pas imposer de package à un skill simple. |
| #867, installation | Conserver son périmètre infra : installation épinglée, comptes/chemins, distribution du socle, check, dry-run et retour arrière. Aucun portage applicatif ou redémarrage métier implicite. |
| #868 / T04, convergence | Migrer les autres consommateurs un par un après T05 et T06, avec une ligne de contrôle par consommateur, preuves, conservation de l'état et arrêt sur échec. Le portage et le premier pilote sont sortis de cette tâche. Un SDK à 0.84.1 n'est pas convergé. |
| [#870 / T05](https://host.tailnet.example/jeremiealcaraz/infra/issues/870), préparation SDK | Nouvelle tâche spécialisée sous la même epic infra : porter et tester chat-pi dans `ai-sdk`, adapter les intégrations dans `agents` et les applications, dont le provider direct MimiBook et le chargeur Telegram ; pins/locks et chemin de distribution vérifiés. Les modifications restent dans les dépôts propriétaires, sans déploiement de service dans cette tâche. |
| [#871 / T06](https://host.tailnet.example/jeremiealcaraz/infra/issues/871), pilote CLI | Nouvelle tâche spécialisée sous la même epic : Jasmine CLI, deux projets, sessions et sauvegarde conservées, ressources réelles, idempotence et retour arrière. Aucun SDK ni autre host basculé avec ce pilote. |

Coordination avec la décision [mimirelation#121](https://host.tailnet.example/jeremiealcaraz/mimirelation/issues/121), fermée : Pi devient le moteur de chat des applis Mimi ; l'AI SDK reste le format de flux vers l'interface. [ai-sdk#55](https://host.tailnet.example/jeremiealcaraz/ai-sdk/issues/55) couvre seulement la mémoire durable de chat-pi, dépend de #866 et #870 et réutilise leur contrat de skills/extensions. [mimirelation#122](https://host.tailnet.example/jeremiealcaraz/mimirelation/issues/122) porte capture et notes vers Pi puis retire le moteur AI SDK ; elle consomme Pi 1.4.0 livré par #870, et sa livraison sur Jasmine se coordonne avec la ligne « Jasmine démo SDK » de #868. Ces liens conservent les périmètres existants.

## Ordre retenu

1. Publier les deux commits ciblés : réparation Node déjà appliquée, puis audit, plan accepté, sources Factory et références Gitea vérifiées. Traiter l'acceptation/clôture de #865 séparément de la publication Git.
2. Synchroniser #861/#863/#864/#866/#868 et créer T05/T06 en lot vérifié, avec parentés et liens retour. La révision des issues déjà ready est explicite : retirer leur seul statut ready pendant la modification, utiliser content_version, relire puis rétablir le même statut ; ne pas changer priorité, type, complexité, assignations ni état. Arrêter et inspecter le journal en cas d'incertitude ; aucun rejeu automatique. À la date de cette synchronisation, #863 gardait son absence de statut et #865 était en review ; #865 a ensuite été explicitement acceptée et fermée.
3. Commencer par **#866** : définir et prouver le contrat avec des fixtures locales en CLI et SDK, sans migration de machines.
4. Après le contrat, **#867 / T03** prépare l'installation infra ; **#870 / T05** prépare les intégrations SDK dans les dépôts propriétaires. Ces travaux peuvent progresser indépendamment.
5. Après #867, **#871 / T06** teste le pilote **Jasmine CLI**, déjà en Pi 1.4.0 et doté d'une sauvegarde workspace. Il ne dépend pas du portage SDK.
6. Après #870 et #871, **#868 / T04** migre Aster CLI/worker, Jasmine démo SDK, Anemone Telegram/Web, Buttercup, Heather et Jonquil ; Marigold seulement si nécessaire. Une opération par consommateur avec son périmètre autorisé, ses versions, ressources, outils, état, sauvegarde, retour arrière et résultat daté. Préserver les runs Aster avant de modifier le wrapper partagé.

Les dépendances ci-dessus sont documentaires et vérifiables ; cette synchronisation n'ajoute pas de dépendances Gitea natives. Les tâches restent sous la même epic, sans couche umbrella supplémentaire. La préparation SDK est suivie ici comme chantier coordonné ; son code appartient à `ai-sdk`, `agents` et aux applications.

## Deux commits ciblés pour ce chantier

### 1. `fix(buttercup): upgrade Mimibook Node to 22.23.4`

- `hosts/buttercup/services/mimibook/runtime-versions.conf`
- `hosts/buttercup/services/mimibook/README.md`
- `hosts/buttercup/services/mimibook/upgrade-node.py`
- `hosts/buttercup/services/mimibook/upgrade-node.sh`
- `tests/inventory/test-mimibook-live.sh`
- `tests/inventory/test-mimibook-node-upgrade.py`
- `justfile` : seule la recette `mimibook-node-upgrade`.

Preuves : quatre tests de refus, fixture locale runtime, ShellCheck, dry-run ; reçu distant complete, dix processus Node courants, service et timer actifs, routes et HTTPS vérifiés. Le retour arrière n'a pas été exécuté. Aucun nouvel apply n'est nécessaire pour publier ces sources.

### 2. `docs(pi): publish the audit and convergence plan`

- `docs/history/audits/2026-11-06-pi-installations.md`
- `docs/decisions/2026-11-06-pi-convergence-plan.md`
- `_factory/epic-pi-global-base-project-resources/{spec.md,tasks-plan.md,lot-issues.md,ai-resume.txt}` : sources acceptées et IDs vérifiés, ajoutées explicitement.
- `_factory/epic-begonia-mimicompo-remote-workspace/{spec.md,tasks-plan.md,lot-issues.md,ai-resume.txt}` : correction du rôle de #863 et des références observées #861/#862/#863 ; autres tâches préservées.

Le commit documentaire ne ferme pas #865 et ne déclare pas le SDK porté.

## Autres changements présents dans le répertoire

Les changements Browallia/Gogcli, l'ajout Plannotator sur Hyacinth, l'accès navigateur de Jasmine et leurs index/inventaires sont des travaux distincts. Ils doivent être revus, validés et publiés dans leurs propres lots par les agents responsables. Les fichiers générés `hosts/README.md`, `hosts/fleet.json`, `hosts/dependencies.md` doivent être régénérés depuis l'ensemble des inventaires retenus pour leur commit.

Publier nos deux commits ne rendra donc pas tout le répertoire propre. Cela donnera une référence Git durable à ce chantier. Ni `git add .`, ni stash/reset des changements étrangers ne sont nécessaires. Avant publication, relire le diff indexé, vérifier la branche et l'état du remote ; ne pas forcer le push. Si une isolation par worktree devient nécessaire pour l'implémentation, la préparer séparément depuis cette référence publiée.

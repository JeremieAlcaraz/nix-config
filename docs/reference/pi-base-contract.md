# Contrat Pi : socle partagé et ressources projet

Document de travail pour [infra#866](https://host.tailnet.example/jeremiealcaraz/infra/issues/866). Cible : `@earendil-works/pi-coding-agent` **1.4.0**, pour le CLI et le SDK. Un premier package et ses tests sont préparés dans `base/` du dépôt `pi-config` (`~/.pi/agent`, anciennement `agents/harness/pi`) ; ils ne certifient pas la convergence d'un consommateur.

## Responsabilités

- `pi-config` maintient un unique socle `base` portable, ses ressources non secrètes, leurs dépendances et leur provenance. Les skills communs viennent d'`agents`. Le fichier `base/resources.json` sélectionne les dossiers de skills, fichiers ou dossiers d'extensions et packages Pi complets. Aucun package.json nécessaire pour un skill simple. Les fichiers associés et les imports locaux conservent leur structure sous `sources/` ; un manifeste Pi explicite référence les ressources sélectionnées. Les fichiers distribuables des packages suivent la sélection npm ; les dépendances npm verrouillées sont préparées séparément sur l'OS cible, sans scripts lifecycle. Une modification nécessite une nouvelle construction puis une distribution explicite.
- `infra` définit l'installation du runtime, la distribution et les comptes dans #867. Un binaire installé globalement ne partage pas automatiquement les ressources, secrets ou sessions d'autres utilisateurs.
- Chaque projet possède ses ressources métier dans `.pi/`. L'intégration qui démarre le SDK choisit explicitement son répertoire de travail, son répertoire d'agent et ses chemins additionnels.
- Chaque consommateur conserve ses credentials, ses sessions et ses données selon son propre contrat. Aucun de ces états ne fait partie de `base`.

Il n'existe pas de deuxième profil à niveaux. Par décision complémentaire du propriétaire, `pi-gitea` fait partie du socle commun partout : ses six skills, helpers, références et sa dépendance YAML sont conservés. L'authentification et les permissions restent propres à chaque consommateur. Le navigateur et les autres ressources métier spécifiques restent dans le projet ou son intégration.

## Composition native à respecter

Le contrat décrit les possibilités natives de Pi 1.4.0 ; il ne promet pas une fusion additive identique pour tous les fichiers.

| Élément | Règle à vérifier dans les tests |
|---|---|
| Répertoire agent | Le défaut peut être remplacé par `PI_CODING_AGENT_DIR` ou `agentDir` côté SDK. Chaque compte doit référencer explicitement `base` sans partager son état privé. |
| Settings et packages | Les settings projet ont priorité selon les règles natives ; les listes de ressources peuvent se combiner. Un package identifié aux deux niveaux est dédupliqué selon son identité et les filtres applicables. |
| Skills | Un doublon de nom ne constitue pas une surcharge universelle : la première occurrence découverte est conservée avec un diagnostic. Dans la fixture 1.4.0 testée, le skill projet est découvert avant le skill du package global et gagne. |
| Extensions et prompts | Les chemins effectivement découverts et les collisions doivent être vérifiés. Une extension exécute du code et peut introduire des outils : elle ne doit pas élargir silencieusement les permissions métier. |
| Instructions système | Un `SYSTEM.md` ou `APPEND_SYSTEM.md` de projet peut remplacer le fichier global correspondant : aucune concaténation générale ne doit être supposée. |
| Confiance | Les ressources locales au projet restent soumises à la confiance Pi. Un démarrage non interactif ou SDK doit établir explicitement la politique utilisée ; l'absence de confiance ne doit pas devenir une approbation implicite. |
| Sessions | Leur emplacement reste indépendant du socle et de son installation ; respecter les options effectives de chaque consommateur. |

Les chemins de `base` doivent être relatifs à un artefact distribué et ne contenir aucun chemin absolu propre au Mac. Les modèles et les identités d'accès sont des paramètres du consommateur, pas des ressources communes.

## Vérifications nécessaires

Avant de déclarer #866 prête pour revue, exécuter les scénarios suivants avec le runtime 1.4.0, dans des répertoires temporaires et sans credentials réels :

1. Deux projets distincts chargent le même socle et chacun ses propres ressources, en CLI et via `DefaultResourceLoader` SDK ; constater les ressources chargées, pas seulement les chemins configurés.
2. Un nom de skill en collision produit le résultat et le diagnostic natifs attendus ; vérifier aussi les priorités pertinentes pour settings, packages, prompts et instructions système.
3. Un projet non approuvé ne charge pas ses ressources protégées ; tester séparément le projet approuvé sans accorder de confiance durable à un vrai projet.
4. Une session SDK de test garde exactement la liste d'outils autorisés, y compris en présence de ressources supplémentaires ; vérifier qu'un outil apporté par une extension est exclu de la liste d'outils active lorsqu'il n'est pas autorisé.
5. Vérifier la portabilité sous un compte Linux isolé, et l'absence de credentials, sessions et chemins Mac dans l'artefact.

### Résultats de la composition complète

Le 2026-11-07, sur le même CT Linux isolé : **8 tests du constructeur** et **34 contrôles CLI/SDK Pi 1.4.0** passent. Le socle contient huit skills, dont les six Gitea ; la fixture séparée prouve la conservation d'une référence de skill, une extension avec import de fichier frère et dépendance YAML, et l'exclusion de son outil hors allowlist. Le hook d'installation synthétique n'est pas exécuté. La sélection npm utilise une copie temporaire sans hooks, après avoir observé que npm sous Linux pouvait exécuter `prepare` malgré `pack --dry-run --ignore-scripts`.

Après relecture (agents `94532cb0`) : un état d'exécution (`sessions`, `runtime`, `.cache`) dans une ressource est refusé au lieu d'être omis silencieusement, et chaque chemin Pi déclaré explicitement par un package doit correspondre à un fichier distribué. Sur le même CT : **10 tests du constructeur** et **34 contrôles CLI/SDK** passent avec ce code exact.

Les **1 084 tests portables Gitea** passent sur une copie du package distribué complétée de ses tests sources ; `PI_RUNTIME_DIR` pointe sur le runtime de test. Le fichier `tests/discovery.test.mjs` est exclu de ce passage car il exige la disposition du harness personnel complet ; sa tentative hors de cette disposition échoue sur l'absence de `harness/pi/settings.json`. Ce passage ne certifie donc pas toute la suite Gitea ni la découverte du harness personnel. La découverte des six skills dans le nouveau socle est vérifiée par les contrôles CLI/SDK ci-dessus. Git a été ajouté au seul CT de test pour les fixtures Git locales ; aucun accès forge métier ni appel modèle.

Construction Linux : `/home/pi-test/work/pi866-final-kuxdyckx/base2` ; fixture : `fixture2` dans le même dossier. Les tentatives antérieures et les logs de diagnostic sont conservés, sans attribuer rétroactivement une réussite aux premiers passages. Le constructeur refuse les symlinks, chemins sortants, fichiers privés usuels et destinations existantes ; les exclusions ne constituent pas un scanner universel de secrets. Les sources sélectionnées restent à examiner. Les dépendances requérant un script d'installation et les lockfiles exclusivement Bun/pnpm nécessitent un support explicite supplémentaire.

### Résultats du premier passage Linux (historique)

Sur le CT temporaire `pi-base-test` (Debian 13, compte `pi-test`, Node 22.23.4, Pi 1.4.0), le script `base/test-contract.mjs` a passé 26 contrôles, dont la vérification explicite des versions CLI et SDK : découverte CLI et SDK pour deux projets, trust positif/négatif, déduplication de package, collision de skill, priorité des settings et de `APPEND_SYSTEM.md`, découverte de prompt et d'extension CLI, et restriction d'outils SDK avec une extension fixture. Les tests n'appellent aucun modèle et utilisent des répertoires temporaires. La vérification négative repose sur l'allowlist native SDK ; elle ne teste pas encore le refus supplémentaire du code `chat-pi` réel, dont le portage 1.4.0 relève de #870. La distribution est livrée par #867 dans [`ops/pi/`](../../ops/pi/README.md) (`just pi plan|build|check|apply|rollback`).

Le chargeur Telegram filtre aujourd'hui les racines de skills ; le SDK Web MimiFit utilise un cwd dédié. Ces contraintes doivent être représentées dans la conception et les tests ; leurs adaptations et le portage SDK sont coordonnés dans #870. Les désactivations explicites de ressources des lanceurs Aster et Jasmine seront traitées lors des tâches d'installation et de pilote, pas supprimées en bloc.

Références : [audit #865](../history/audits/2026-11-06-pi-installations.md), [plan accepté](../decisions/2026-11-06-pi-convergence-plan.md), [documentation Pi des packages](https://pi.dev/docs/latest/packages), [SDK](https://pi.dev/docs/latest/sdk) et [sécurité](https://pi.dev/docs/latest/security). Les liens `latest` peuvent évoluer ; la preuve doit utiliser le runtime effectivement épinglé à 1.4.0.

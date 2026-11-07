# Contrat Pi : socle partagé et ressources projet

Document de travail pour [infra#866](https://host.tailnet.example/jeremiealcaraz/infra/issues/866). Cible : `@earendil-works/pi-coding-agent` **1.4.0**, pour le CLI et le SDK. Un premier package et ses tests sont préparés dans `agents/harness/pi/base/` ; ils ne certifient pas la convergence d'un consommateur.

## Responsabilités

- `agents` maintient un unique socle `base` portable, ses ressources non secrètes, leurs dépendances et leur provenance. Le fichier `agents/harness/pi/base/resources.json` sélectionne les fichiers de skills et d'extensions à inclure ; une modification nécessite une nouvelle construction puis une distribution explicite. Le constructeur actuel copie seulement les fichiers listés : les extensions multi-fichiers ou à dépendances supplémentaires nécessitent un support dédié.
- `infra` définit l'installation du runtime, la distribution et les comptes dans #867. Un binaire installé globalement ne partage pas automatiquement les ressources, secrets ou sessions d'autres utilisateurs.
- Chaque projet possède ses ressources métier dans `.pi/`. L'intégration qui démarre le SDK choisit explicitement son répertoire de travail, son répertoire d'agent et ses chemins additionnels.
- Chaque consommateur conserve ses credentials, ses sessions et ses données selon son propre contrat. Aucun de ces états ne fait partie de `base`.

Il n'existe pas de deuxième profil à niveaux. Une ressource Gitea ou navigateur nécessaire à un projet appartient à ce projet ou à son intégration, avec ses propres permissions ; elle n'est pas introduite dans tous les services via `base`.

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

### Résultats du premier passage Linux

Sur le CT temporaire `pi-base-test` (Debian 13, compte `pi-test`, Node 22.23.4, Pi 1.4.0), le script `agents/harness/pi/base/test-contract.mjs` a passé 26 contrôles, dont la vérification explicite des versions CLI et SDK : découverte CLI et SDK pour deux projets, trust positif/négatif, déduplication de package, collision de skill, priorité des settings et de `APPEND_SYSTEM.md`, découverte de prompt et d'extension CLI, et restriction d'outils SDK avec une extension fixture. Les tests n'appellent aucun modèle et utilisent des répertoires temporaires. La vérification négative repose sur l'allowlist native SDK ; elle ne teste pas encore le refus supplémentaire du code `chat-pi` réel, dont le portage 1.4.0 relève de #870. La distribution définitive du bundle reste à compléter dans #867.

Le chargeur Telegram filtre aujourd'hui les racines de skills ; le SDK Web MimiFit utilise un cwd dédié. Ces contraintes doivent être représentées dans la conception et les tests ; leurs adaptations et le portage SDK sont coordonnés dans #870. Les désactivations explicites de ressources des lanceurs Aster et Jasmine seront traitées lors des tâches d'installation et de pilote, pas supprimées en bloc.

Références : [audit #865](pi-installations-audit.md), [plan accepté](pi-convergence-plan.md), [documentation Pi des packages](https://pi.dev/docs/latest/packages), [SDK](https://pi.dev/docs/latest/sdk) et [sécurité](https://pi.dev/docs/latest/security). Les liens `latest` peuvent évoluer ; la preuve doit utiliser le runtime effectivement épinglé à 1.4.0.

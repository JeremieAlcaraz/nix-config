# Proposition d'issue — Notion déclaratif pour Hermes sur Hyacinth

Statut : **approuvée, créée et claim — [#844](https://host.tailnet.example/jeremiealcaraz/infra/issues/844)**.
Implémentation et procédure : [NOTION.md](NOTION.md). Import, injection et
activation réalisés après accords ciblés ; terminal Hermes et lecture API de la
base autorisée validés. Le restart a été approuvé séparément avant exécution.
Audit en lecture seule le 5 octobre 2026, CT113 sur Crocus, gateway PID 118740.
Aucun secret déchiffré, aucun appel authentifié à Notion et aucun restart.

## Titre proposé

**Inject declarative Notion credentials into Hermes on Hyacinth**

Type : task ; priorité proposée `priority:p2` ; complexité `complexity:c2`.

## Pourquoi cette issue ?

Hermes dispose du skill Notion mais pas de ses credentials. Il faut rendre
l'accès reproductible depuis infra, sans copier un profil macOS, faire un login
interactif dans le CT ni conserver une clé en clair dans Git ou dans les issues.

## Audit confirmé

- Skill **`productivity/notion/SKILL.md`, version 2.0.0**, réellement présent dans
  `/root/c/agents/harness/hermes-runtime/skills`, cible du lien runtime `skills`.
  Il exige `NOTION_API_KEY`, utilise curl en fallback et peut utiliser `ntn`.
  La copie live comporte des différences avec celle de Marigold : ne pas l'écraser.
- `NOTION_API_KEY` et `NOTION_API_TOKEN` absents/non renseignés à la fois dans
  `/root/.local/state/hermes-runtime/.env` et l'environnement du gateway actif.
  `NOTION_KEYRING` et `NOTION_WORKSPACE_ID` également absents. Valeurs non affichées.
- `ntn` absent du PATH du gateway et des chemins usuels ; cela **ne bloque pas**
  l'accès REST/curl prévu par le skill.
- `.env` runtime est déjà mode **0600** et chargé par `EnvironmentFile` dans
  `hosts/hyacinth/services/hermes-gateway/systemd/hermes-gateway.service`.
- `sync-runtime.sh` peut remplacer le runtime depuis Marigold ; ce n'est pas une
  convergence de secret Notion ciblée. `apply.sh` touche source, dépendances et
  plusieurs intégrations : **ne pas l'utiliser pour injecter seulement Notion**.
- Aucun chemin de clé Notion trouvé dans les manifestes SOPS `secrets/common.yaml`
  et `hosts/hyacinth/services/hermes-gateway/secrets/hermes-gateway.yaml`.
  Audit des noms de clés chiffrées uniquement, sans déchiffrement.
- Le manifeste workload contient actuellement le secret Restic ; son script
  `setup-backup.sh` fournit déjà le précédent local : staging privé, SOPS, fichiers
  atomiques 0600. Il ne déploie pas les credentials de l'agent.

## Solution proposée

1. Utiliser la connexion interne existante indiquée par l'utilisateur : référence
   1Password **`notion-prod-interne-api-token`**. Coffre, identifiant d'item et champ
   exact restent à confirmer, sans inventer de référence `op://`. Ne pas récupérer
   la valeur pendant la proposition. Lors de l'import approuvé, transférer le champ
   directement de 1Password vers SOPS via un flux contrôlé, sans affichage, capture
   dans le contexte agent, argv, substitution shell ou historique. Respecter la
   procédure 1Password du harness et nettoyer tout staging privé sur erreur.
   Ne pas reprendre le profil/login Notion personnel de Marigold.
2. Ajouter une clé canonique `notion.api_token` au manifeste workload existant
   `hosts/hyacinth/services/hermes-gateway/secrets/hermes-gateway.yaml`, et le
   placeholder correspondant dans `.yaml.example`. Si une clé réellement partagée
   est identifiée ultérieurement, la référencer depuis `secrets/common.yaml` sans
   dupliquer sa valeur dans plusieurs manifestes.
3. Ajouter une commande ciblée depuis infra :
   `just hyacinth-notion-secrets <dry-run|check|apply>` (nom proposé).
   Déchiffrer uniquement en staging privé ; convergence atomique et idempotente
   des clés Notion gérées dans la **configuration live**, sans remplacer `.env`.
   Exposer `NOTION_API_KEY` ; si le chemin CLI est retenu, matérialiser aussi
   `NOTION_API_TOKEN` depuis la même source et configurer l'absence de keyring.
   Ne pas supposer une interpolation entre variables dans un EnvironmentFile.
4. Vérifier explicitement les priorités `.env`/environnement processus et les
   futures synchronisations, pour éviter une réintroduction de credentials
   périmés. Préserver toutes les clés non gérées, config, auth, skills, historique,
   approvals et version du release ; aucun build/update Hermes dans ce flux.
5. Activation des nouveaux credentials via **restart planifié après accord
   séparé**, en utilisant le protocole planned-stop et en évitant une session
   active. Rotation/révocation et retour arrière documentés sans log de valeur.
6. Accorder manuellement à la connexion les pages/bases autorisées dans Notion.
   Injection de la clé et permissions Notion sont deux prérequis distincts.

La référence 1Password est une métadonnée, jamais une clé API en clair. Une fois
l'import fait, SOPS est la source déclarative de déploiement ; 1Password reste la
source d'import opérateur, sans récupération automatique à chaque restart. Examiner
les consommateurs de la clé de production avant de choisir sa portée workload ou
commune. La réutilisation d'une clé partagée augmente le périmètre d'accès : ne pas
révoquer/faire tourner cette clé depuis Hyacinth sans coordonner ses consommateurs.

Une connexion interne limite le périmètre aux ressources explicitement partagées.
« Accéder à tout » signifie ici tout le périmètre autorisé à cette connexion,
pas un contournement des droits Notion ni un accès garanti à tout le workspace.
Un PAT personnel est désormais supporté par Notion mais agit avec les permissions
de son propriétaire : alternative à arbitrer explicitement, pas le défaut.
L'installation de `ntn` peut rester un suivi séparé ; commencer par le fallback
REST évite de mêler installation de CLI et déploiement du secret.

## Fichiers envisagés

- `hosts/hyacinth/services/hermes-gateway/secrets/{hermes-gateway.yaml,hermes-gateway.yaml.example,README.md}`
- Nouveau script ciblé dans `hosts/hyacinth/scripts/`, entrée `justfile`.
- Helpers partagés `ops/proxmox/lxc-app-host/runtime-file.sh` si pertinents.
- Runbook Hyacinth et tests offline du rendu/convergence.
- Skill/contrat Notion à revoir seulement si nécessaire, sans écraser la branche live.

## Conditions de réalisation et tests

- [ ] Référence 1Password complète confirmée, import aveugle approuvé et testé avec
      un faux secret ; aucune récupération de valeur par l'agent lors du planning.
- [ ] Source canonique SOPS, règle `.sops.yaml` vérifiée, consommateurs partagés et
      périmètre de permissions confirmés ; absence de duplication de la clé.
- [ ] Dry-run sans SSH, déchiffrement, secret, mutation ou restart.
- [ ] Tests avec faux tokens : idempotence, alias, clés étrangères conservées,
      écriture atomique 0600, refus si clé absente/invalide et nettoyage sur erreur.
- [ ] Absence de secret dans argv, Git, stdout/stderr, diff, commentaire et traces.
- [ ] L'environnement réellement utilisé par un outil Hermes reçoit la variable,
      pas seulement un shell SSH. `check` n'affiche que présence et résultat.
- [ ] Sync ultérieure ne supprime/remplace pas silencieusement les clés gérées.
- [ ] Après accord de restart : `GET /v1/users/me`, puis lecture d'une page de test
      explicitement autorisée ; aucune création/modification de données de test.
- [ ] Diagnostic différencié : clé absente, rejet d'auth, défaut de partage Notion.
- [ ] Version API explicitement choisie et compatible avec le skill : celui-ci cite
      `2025-09-03`, la documentation actuelle utilise `2026-03-11`. Pas de changement
      implicite de version API pendant le déploiement du secret.
- [ ] Rotation, révocation et restauration reproductibles, sans mise à jour Hermes.

## Hors scope

OAuth interactif/public, Notion MCP, Workers, publication réseau, nouveaux hosts,
installation Desktop, accès au navigateur personnel, migration du runtime, clé en
clair ou requête d'écriture Notion sans autorisation dédiée.

## Références consultées

- Skill live `productivity/notion/SKILL.md`, service systemd et scripts infra cités.
- Documentation officielle : <https://developers.notion.com/guides/get-started/authorization>
  (token interne, environnement/secret manager, partage explicite des pages,
  distinction entre connexion interne, PAT et OAuth public).

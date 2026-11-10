# Accès Gitea autonome — infra#879

## Modèle retenu

Décision propriétaire : **un seul compte de service et un seul jeton API commun pour les workspaces**, stockés dans **un seul item 1Password `gitea-workspace`**. Compte et token Gitea portent également `gitea-workspace` : anglais, lowercase kebab-case. Le nom du compte est libre sur la forge au contrôle du 8 novembre 2026.

Le compte est un Bot restreint, non administrateur. Il reçoit les dépôts nécessaires comme collaborateur `write`, au fur et à mesure. Tous les hosts recevant le token partagent donc les droits cumulés du compte. Une rotation/révocation du token concerne tous ces consommateurs.

Scopes API : `read:repository,read:user,write:issue`. La limitation aux dépôts privés vient des permissions du compte, pas du token. Les dépôts publics restent lisibles. `write:issue` autorise aussi la suppression d’issues/commentaires ; les règles de consentement pi-gitea restent applicables.

**Aucun jeton administrateur central ni jeton API propre à Jasmine.** Les modes précédents `--admin-api`, `--bootstrap-admin` et `--provision` ont été retirés. Les commandes et pièces jointes historiques correspondantes dans Inbox sont obsolètes. Le token partagé porte l’API ; Git sur Jasmine conserve sa deploy key déjà fonctionnelle et sauvegardée sous SOPS, sans nouvel item SSH 1Password par host dans ce pilote.

## État réel

Git fonctionne sans agent Mac : lecture, push d’une branche temporaire puis suppression vérifiée. Cette clé SSH est refusée sur le dépôt privé infra. Le checkout et la session Pi ont été préservés ; une restauration isolée de la clé depuis SOPS a authentifié une lecture, puis les fichiers temporaires ont été supprimés.

Le premier POST `/admin/users` avec Pi-Issues avait reçu 403 : ce token ne porte pas les scopes admin de son compte. Aucun compte/token API n’a été créé. Journaux historiques : `/tmp/i859/879-access-setup.jsonl`, `/tmp/i859/879-git-setup.jsonl`. Ne pas rejouer ces opérations.

Connexion Desktop 1Password autorisée et vérifiée dans la session tmux dédiée `op-gitea-provisioning`, compte `my.1password.eu`. Aucun coffre/item n’a été énuméré. Le coffre `Personal` est confirmé. L’item propriétaire existant `Personal/gitea` a été identifié par son ID immuable et utilisé sans afficher ses valeurs ; aucune saisie locale n’est désormais nécessaire.

La tentative réelle du 8 novembre 2026 a créé le compte `gitea-workspace` ID **3** et le token ID **15**, puis a reçu HTTP 400 au PATCH Bot : le payload passait `login_name`, interdit pour un Bot par le code officiel. Lors de cet échec, l’état relu était : compte `User`, restreint, non-admin, privé ; seul token ID 15 aux scopes attendus ; item partagé absent ; aucune installation sur Jasmine. Le secret du token n’a pas été sauvegardé avant ce refus et Gitea ne le restitue pas en lecture. Le journal original est conservé sous `~/.local/state/infra/gitea-workspace/bootstrap-from-1password-20261108.jsonl`.

Le flux corrigé applique les restrictions Bot **avant** de créer le token, puis le sauvegarde immédiatement dans 1Password. Après accord explicite du propriétaire dans le chat (« ok go »), la reprise distincte `--recover-orphan-token-15` a été **exécutée une seule fois et vérifiée**. Elle a contrôlé les IDs 3/15 et les scopes, appliqué les restrictions Bot, révoqué uniquement le token 15, puis créé le token **16**, sauvegardé dans l’unique nouvel item `Personal/gitea-workspace` (ID immuable `qj64mr65u6h5v6g56xjwvgdnim`) avant installation sur Jasmine. Le journal original reste intact ; journal de reprise : `~/.local/state/infra/gitea-workspace/recover-orphan-token-15-20261108.jsonl`. **Ne pas rejouer ce mode** : son état initial n’existe plus.

État final relu : compte ID 3 **Bot**, restreint et non-admin ; **un seul token actif, ID 16**, aux scopes attendus ; token 15 absent. La configuration locale de provisioning référence désormais l’ID immuable de l’item. Depuis Jasmine : credential identique à 1Password, identité `gitea-workspace`, permissions collaborateur `push` sans `admin` sur MimiRelation, lecture des issues OK et endpoint admin refusé 403. Git sans agent et permissions privées des fichiers restent OK. Aucun test n’a écrit une issue métier. La preuve en lecture ne remplace pas une preuve d’écriture API ou une validation Telegram.

## Initialisation unique

Copier `gitea-access-op.json.example` vers un fichier de configuration contenant le coffre exact. Aucun secret dans ce JSON. Le script refuse `REPLACE` et les anciennes configurations à items admin/host distincts.

Toutes les opérations 1Password s’exécutent dans la même session tmux persistante authentifiée, avec compte et coffre explicites. Un éventuel service account doit être explicitement fourni pour ces accès ; aucun credential 1Password n’est installé sur un workload.

Pour la création unique, depuis un terminal local attaché à cette session :

```bash
python3 hosts/jasmine/services/mimirelation-dev/bootstrap-gitea-workspace.py --config /absolute/gitea-access-op.json --journal /absolute/gitea-workspace-bootstrap.jsonl
```

Le wrapper demande le mot de passe Gitea du propriétaire `jeremiealcaraz`, et son code 2FA si nécessaire. La saisie n’est pas affichée. Ces valeurs ne passent ni par le chat, ni par argv, ni par un fichier : le contrôleur les reçoit sur stdin et les utilise en BasicAuth pour l’API. Il ne crée aucun PAT administrateur et ne stocke pas le mot de passe propriétaire dans 1Password.

Le contrôleur vérifie le helper distant, l’absence du compte/item communs et l’identité administrateur du propriétaire. Il crée le compte et applique les restrictions Bot sans création de dépôts/organisations/hooks/imports. Ce PATCH omet `login_name` et `password`, incompatibles avec le type Bot. Il crée ensuite un unique token ciblé avec l’authentification propriétaire et le sauvegarde immédiatement dans **le même item** `gitea-workspace`, avec vérification par relecture. Puis il accorde le dépôt MimiRelation et relit l’item par ID immuable avant installation sur Jasmine.

L’item contient `account`, `origin`, `repositories`, `scopes` et `api_token`. Le Bot n’utilise pas d’authentification par mot de passe ; la récupération/rotation utilise l’accès propriétaire existant `gitea`, sans nouvel item administrateur. Le host reçoit uniquement son identité et le token commun. Le mot de passe aléatoire transitoire employé à la création du compte n’est pas installé sur un host.

Une erreur après création d’un compte/token ou pendant le stockage peut laisser un état partiel : conserver le journal, inspecter les faits et ne pas relancer automatiquement. Les IDs créés sont journalisés ; les valeurs secrètes ne le sont jamais. En cas de token perdu avant stockage, révoquer explicitement son ID avant une nouvelle création autorisée. Les scripts ne suppriment ni ne révoquent automatiquement aucun accès.

## Installation et vérification

L’installation d’un token déjà préparé ne lit que l’item commun, sans authentification propriétaire et sans créer de compte/token/item :

```bash
node hosts/jasmine/services/mimirelation-dev/gitea-access-op.mjs --install --config /absolute/gitea-access-op.json --journal /absolute/jasmine-workspace-install.jsonl
```

Le contrôleur reste épinglé à Jasmine/MimiRelation pour le pilote ; le helper, le checkout et l’accès Git doivent être préparés. Le SHA256 du helper doit correspondre à la source. La configuration API doit être absente ; pas de remplacement ou de rotation implicite. Pour une reconstruction, restaurer d’abord l’accès Git selon les sauvegardes existantes, puis installer le même token depuis 1Password.

```bash
node hosts/jasmine/services/mimirelation-dev/gitea-access-op.mjs --verify --config /absolute/gitea-access-op.json --journal /absolute/jasmine-workspace-verify.jsonl
```

La vérification compare le token runtime à celui de l’item sans afficher sa valeur. Les requêtes API partent de Jasmine : identité `gitea-workspace`, non-admin, droits collaborateur attendus sur MimiRelation, lecture des issues et refus des endpoints admin. Aucun test ne crée/modifie/supprime une issue ou un hook. On ne prétend plus prouver une séparation d’accès entre hosts : le compte est partagé. Les scopes sont vérifiés à la création et dans l’item ; la vérification en lecture ne constitue pas une tentative d’écriture refusée.

Runtime : `/var/lib/mimirelation-gitea` en 0700, clé privée et `tea.json` en 0600. Les processus root de Jasmine peuvent les lire. Les lanceurs exportent seulement `GITEA_CONFIG_PATH`, jamais le token. Le host fonctionne ensuite sans Mac et sans connexion permanente à 1Password.

Git utilise sa clé explicite avec `IdentityAgent=none`, `IdentitiesOnly=yes`, `BatchMode=yes` et clés d’hôte connues obligatoires. TUIOS attach ne sonde ni le Mac ni Gitea ; aucun redémarrage requis. Le relais Mac reste optionnel par `manage.py relay-agent`.

## Sauvegarde, flotte et révocation

Le manifeste SOPS `secrets/mimirelation-dev.yaml` conserve la sauvegarde historique de la clé Git, pas le nouveau token API commun. Ce fichier est local et non publié. Ne pas le présenter comme une sauvegarde distante ou une sauvegarde complète de l’API. La source durable du token est l’unique item 1Password.

Pour ajouter un dépôt : le propriétaire accorde le compte commun comme collaborateur et actualise la liste des dépôts dans le même item ; **aucun nouveau token**. `ops/gitea/` fournit les briques réutilisables. L’intégration déclarative des autres hosts relève de #862/#863 après preuve du pilote ; aucun déploiement flotte dans #879.

Pour retirer un dépôt à tous les consommateurs, supprimer sa collaboration avec le compte partagé. Pour retirer un host, retirer son fichier local puis son accès de provisioning ; une copie du token déjà exfiltrée reste valable tant que le token commun n’est pas révoqué. Pour révoquer/faire tourner le token commun : identifier tous les consommateurs, préparer et diffuser le remplacement explicitement, puis révoquer l’ancien. Une telle rotation n’est pas exécutée automatiquement.

## Telegram et validation

Aucun daemon/worker Telegram n’a été trouvé sur Jasmine. Les workers isolés du contrat `pi-telegram-channel/docs/infra-handoff.md` appartiennent au host du daemon ; un test SSH n’est pas un test Telegram. La route téléphone reste à établir avec #871/#880. Les autres exécuteurs concernés pourront recevoir le même token commun via la procédure déclarée.

Les tests locaux couvrent lifecycle Git, refus, vérification de credentials, initialisation API → un seul item → installation, réinstallation avec le même item sans création supplémentaire, et échec de stockage sans rejeu. Les fixtures sont synthétiques et ne remplacent pas une preuve réelle d’initialisation Gitea/1Password. Après correction, 26 tests ciblés passent (12 Node, 8 lifecycle, 6 workspace), dont refus Bot avant création d’un token, reprise de l’orphelin ID 15 et refus de reprise si son ID dérive. Le CLI 1Password 2.31.1 est validé à blanc avec `--template /dev/stdin` ; l’argument positionnel `-` ignorait le document JSON.

Sources : OpenAPI installée 28.2.0 https://host.tailnet.example/swagger.v1.json ; authentification et création des tokens https://docs.gitea.com/development/api-usage/ ; CLI 1Password https://www.1password.dev/cli/reference/management-commands/item ; skill local `~/code/agents/skills/one-password/SKILL.md`.

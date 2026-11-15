# Capacités et agents par host — infra#862

Les déclarations sont maintenant dans `hosts/<host>/`, séparées en petits fichiers. La [matrice unique](../../docs/reference/agents-by-host.md) est générée depuis ces déclarations et les inventaires frais. Les réponses des interviews sont [archivées](archive/host-preferences.json) et ne configurent plus rien.

## Organisation

- `inventory.yaml` reste propriétaire de l'identité, de l'OS, des workloads et de leurs dépendances.
- `capabilities.yaml` décrit les capacités locales demandées et les choix encore incomplets. `assistance` vaut `local`, `shared`, `none` ou `undecided`.
- `agents/<nom>.yaml` existe uniquement sur le host d'exécution : moteur, canaux, workspace et connexions. Son nom doit être unique dans la flotte. Aucun répertoire vide n'est requis.
- `catalogue.json` définit les prérequis, l'adaptateur disponible et ses limites. Aucune commande shell arbitraire n'est acceptée dans une déclaration.
- `shared-groups.json` conserve les demandes Telegram/métier des groupes Matrix et infra en attente de placement. Après décision, `agent` référencera une vraie déclaration locale. La liste des hosts ciblés vient de leurs `shared_group`, sans seconde liste à éditer.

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

Une capacité absente de `requested` n'autorise aucune désinstallation. `undecided` est explicite ; un nouveau host sans `capabilities.yaml` est affiché inconnu et ne reçoit aucune cible d'installation. Les choix existants : 17 Pi, 1 Hermes, 15 hosts accompagnés par un agent partagé, 15 sans nouvel agent, 2 incomplets.

## Commandes

```sh
just capabilities validate
just capabilities plan calendula
just capabilities matrix
just capabilities matrix-check
just capabilities check jasmine
just capabilities-test
```

`validate`, `plan`, `matrix` et `matrix-check` sont hors ligne. Le `plan` actuel expose la déclaration et la disponibilité des modules ; il ne compare pas encore cette cible avec l'état réel. Le futur plan observé est spécifié dans #888. Sans host, `just capabilities` donne le plan de toute la flotte ; les opérations distantes exigent toujours un host unique. `matrix` écrit uniquement la documentation générée. Les checks d'inventaire incluent validation, fraîcheur de la matrice et tests de ce contrat.

`check` ouvre une connexion SSH root non interactive à un seul host actif. Il observe PATH, les exécutables explicitement déclarés et l'existence des chemins déclarés, sans lire de credential, appeler une API ou modifier un service. Les résultats sont bornés : `reachable`, `present`, `metadata-present`, `not-on-path`, `unverified`. Une observation inconnue ou un binaire absent donne le code 1 ; un transport impossible donne 2. La sortie porte toujours `certified: false` : présence d'un fichier, provider fonctionnel, droits Git/API et restauration sont des preuves différentes. Aucune preuve historique n'est transformée en installation actuellement certifiée.

## Installation actuellement reliée

Le catalogue expose **l'adaptateur Pi sur Debian/Ubuntu**. `pi_account` sélectionne son compte global ; les 16 hosts compatibles utilisent initialement `root` et `~/.pi/agent`. Cela prépare le runtime global, pas l'identité système d'un assistant applicatif. Les profils applicatifs existants et leurs credentials restent distincts. Aster conserve son transport Tailscale et son compte exacts. `ops/pi/manage.py` lit directement ces déclarations : l'ancien `hosts/aster/pi.json` a été migré, sans double saisie.

```sh
just capabilities plan calendula
# Après revue du plan, reprendre son champ sha256 :
just capabilities apply calendula --capability pi --plan-sha256 <empreinte>
```

L'empreinte inclut le plan, les inventaires, les déclarations, les schémas, le catalogue, le code de l'orchestrateur et celui de l'installateur Pi avec ses pins/lockfiles. Elle est relue avant dispatch. L'apply sélectionné appelle une seule fois l'installateur existant ; aucun retry automatique. Celui-ci refuse les lanceurs étrangers et les releases altérées, conserve les releases précédentes et ne redémarre aucun agent. Après un résultat incertain, observer l'état avant toute nouvelle opération.

Un `apply` global contenant une capacité sans adaptateur **refuse avant toute mutation**. Le plan présente les limitations par capacité. Aucun apply distant n'a été exécuté lors de la migration des déclarations. `just pi` conserve ses commandes existantes, notamment check/rollback ; ses anciennes cibles `pi.json` restent lisibles en repli pour d'autres utilisateurs, avec refus des doublons.

## Ce qui reste à intégrer avant une installation complète

La [spécification de convergence idempotente (#888)](../../docs/reference/host-capabilities-convergence.md) définit le comportement à implémenter : observer l'état réel, planifier les différences, appliquer uniquement les changements nécessaires et vérifier le résultat. Elle décrit l'adoption de l'existant, les preuves d'un second passage sans changement et les lots d'implémentation proposés. Elle ne rend pas les étapes ci-dessous exécutables et n'ajoute pas de champ aux schémas actuels.

Un « adaptateur » du catalogue est simplement un **module d'installation et de vérification partagé**. Le YAML demande une capacité ; le programme choisit le module compatible. L'utilisateur n'a pas à écrire un script par host ni à sélectionner un adaptateur.

Les demandes sont enregistrées ; elles ne sont pas présentées comme des intégrations fonctionnelles :

- Workspaces et Git : dépôts et chemins vérifiés, accès autonomes et migration des sources par projet. Ne jamais convertir automatiquement un miroir Mutagen ou écraser un checkout. Jasmine et la source Hyacinth sont déclarés pour adoption, sans déplacement.
- API Gitea : même token commun, clés SSH Git distinctes. Le contrôleur credential de Jasmine demeure un pilote fixe ; sa généralisation est encore nécessaire. Les références `op://` n'affichent ni ne lisent les valeurs. Un droit YAML ne réduit pas les droits serveur du token commun.
- Backup : préciser les contrats manquants et certifier une restauration isolée. Le backup des données applicatives ne prouve pas la sauvegarde du workspace. Aucun prune/restore/timer implicite.
- TUIOS : intégrer le daemon épinglé et le lancement des sessions. `tuios-tools` ne remplace pas le daemon. Ne pas redémarrer Jasmine pour adopter une déclaration.
- Hermes : préserver la source, les patches et le gateway ; #885 conserve son activation séparée.
- NixOS : l'installation Pi de Mimosa reste bloquée, en attente d'un adaptateur Magnolia conforme à la procédure cache-first. Aucun Nix sur Marigold.
- Telegram : rattacher ou réutiliser les bots existants, choisir le mode du pilote #882, puis vérifier un seul poller par credential. Un canal demandé ne démarre pas de daemon.
- Actions métier : chaque connexion cible un vrai service `host/workload` ou un host explicite. Pour l'instant `integration: null`, `state: pending`, aucun credential et aucune permission. Une intégration inexistante ne peut pas être déclarée active. Réutiliser les assistants applicatifs avant d'en créer un second.

Le placement/moteur Matrix et infra attend la décision utilisateur. Freesia et Orchid conservent leurs choix incomplets ; l'agent sur téléphone reste à étudier. Le regroupement des conteneurs Matrix ne fait pas partie de cette mise en place.

## Ancien prototype de workspace

`plan.py` conserve le contrat JSON expérimental précédent : chemins Git/API séparés, SSH sans agent et sources/exclusions de sauvegarde. Il demeure hors ligne et n'accepte pas directement les nouveaux YAML d'agents. Aucun apply générique n'en découle.

```sh
python3 tests/inventory/test-remote-workspace-plan.py
python3 tests/inventory/test-host-capabilities.py
```

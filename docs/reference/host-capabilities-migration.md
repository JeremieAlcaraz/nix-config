# Migration vers les capacités et agents déclarés par host

La structure proposée a été acceptée puis mise en place dans le dépôt pour les 50 hosts. La **[matrice unique par host](agents-by-host.md)** est désormais générée depuis leurs déclarations ; elle contient les colonnes accès distant, workspace, Git, API Gitea et sauvegarde du workspace en plus des moteurs et canaux. Les [réponses d'origine](../../ops/remote-workspace/archive/host-preferences.json) sont archivées.

## Organisation mise en place

```text
hosts/<host>/
├── README.md             rôle et liens utiles
├── inventory.yaml        identité, placement, réseau et workloads
├── capabilities.yaml     capacités locales demandées, ou choix incomplet
├── agents/               facultatif : uniquement les agents exécutés ici
│   └── <agent>.yaml      moteur, canaux, workspace et connexions
└── services/             configuration et intégrations des applications
```

Chaque host existant a son petit fichier de capacités. Seuls les 18 hosts avec agent local ont un dossier `agents/`. Un host accompagné par un agent partagé reste sans agent local. Aucun fichier ne provoque une désinstallation.

Le catalogue, les commandes, les schémas et leurs limites sont décrits dans le [contrat opératoire](../../ops/remote-workspace/README.md). `just capabilities plan <host>` affiche la situation détaillée de chaque host : capacités demandées, actions prises en charge, limitations et informations restant à compléter. Cela remplace la seconde table de migration manuelle.

## Transfert des déclarations

- Les choix des deux interviews sont transférés dans les fichiers par host. Un test les compare à l'archive, y compris Telegram, actions, remarques et indécisions.
- Le lecteur de `just pi` consomme maintenant `pi_account` dans `capabilities.yaml`. Aster conserve son compte et son transport Tailscale ; son ancien `pi.json` n'est plus une deuxième source.
- La matrice est régénérée par `just capabilities matrix` et contrôlée par les guardrails. Son état cible ne prétend pas prouver une installation.
- Le runtime applicatif, les bases, les sessions, les jobs et les timers n'ont pas été modifiés. Les cases ❌ signifient toujours absence de nouvel ajout demandé.

## Ordre proposé pour les opérations distantes

1. **Calendula** : premier plan complet à préparer, avec le vrai dépôt MimiRemind déclaré dans sa release. Le workspace agent est distinct du binaire et de la base sous `/opt/reminderd` ; aucune bascule de l'application n'est implicite.
2. **Jasmine, Hyacinth et Aster** : adopter l'existant. Préserver le workspace canonique et ses variantes sur Jasmine ; la source, les modifications et le gateway Hermes sur Hyacinth ; les jobs, runs et le pilote non canonique sur Aster.
3. **Autres agents locaux** : préparer les accès et backups, puis installer les capacités prises en charge. Bluebell conserve son checkout éditorial distinct. Buttercup conserve son contrôleur de propositions et ses worktrees. Les miroirs Mutagen de code ne sont pas convertis automatiquement. Les profils et assistants applicatifs existants doivent être réutilisés lorsque possible.
4. **Matrix et infrastructure** : créer les deux agents sur les hosts choisis, puis leurs connexions vérifiées aux services/hosts cibles. Les choix de Telegram et d'actions sont conservés ; placement, moteur et opérations détaillées restent incomplets.

Freesia et Orchid restent en attente de choix. Pour Orchid, l'agent exécuté sur téléphone exige une étude de compatibilité ; Telegram reste conditionnel. Aucun ajout d'agent n'est demandé sur les 15 autres hosts. Les hosts retirés conservent leur inventaire et leur historique. Begonia/MimiCompo sera ajouté après sa déclaration réelle (#873).

## Mise en service

La [spécification de convergence idempotente (#888)](host-capabilities-convergence.md) fixe le futur parcours déclaration → observation → plan des écarts → application → vérification. Ses [lots d'implémentation proposés](host-capabilities-convergence.md#10-lots-dimplémentation-proposés) séparent moteur/Pi, accès/workspace, sessions/backup, instances/canaux et pilote métier Calendula. Ces lots ne sont pas encore des issues créées ni une autorisation d'installation. Jasmine sert de parcours d'adoption sans réinstallation.

Les déclarations, la validation, la matrice et l'adaptateur Pi sont implémentés. L'installation complète des workspaces, accès Git/API, backups, TUIOS, Telegram et outils métier exige encore leurs adaptateurs ou configurations propres. Le plan refuse ces étapes avant mutation au lieu de les présenter comme exécutables.

Les intégrations à écrire sont documentées dans le [contrat opératoire](../../ops/remote-workspace/README.md#ce-qui-reste-à-intégrer-avant-une-installation-complète). L'activation d'un agent, d'un bot ou d'un runtime demeure une opération distincte, préparée avec son impact concret. Aucun second poller pour un même bot ; le token API commun `Personal/gitea-workspace` reste séparé des identités SSH Git.

Coordination : #888 pour le cadrage de la convergence, #862 pour le contrat réutilisable, #863 pour le socle Pi, #878 pour les mises à jour ciblées, #882 pour Telegram Jasmine, #885 pour Hermes et #886 pour Aster. Le regroupement éventuel des conteneurs Matrix est indépendant.

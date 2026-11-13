# Convergence des workspaces Aster et Hyacinth

État observé le 12 novembre 2026 ; diagnostic et cible, pas une activation.

## Référence Jasmine

`/srv/mimirelation-dev/mimirelation` est un checkout Git ; le worktree `mimirelation.pi-engine` y est lié. Le service `mimirelation.service` et le timer `mimirelation-workspace-backup.timer` sont actifs. L'ancien timer `jasmine-workspace-backup.timer` est désactivé ; ce n'est pas le timer courant. Git autonome et accès API en lecture ont été vérifiés séparément lors de #879. `remote` est le choix par défaut des déclarations LXC, mais le créateur de workspace réutilisable #862 n'est pas livré.

## Hyacinth : source et release

- Service actif : `hermes-gateway.service`, répertoire `/root/c/hermes-agent`, lien vers `/root/c/hermes-agent.releases/83eef741bd07d5d39d5d5ecb4b9bba022c9544fb`, sans `.git`. La version indiquée est 0.21.5.
- Fork sur Marigold : `~/code/hermes-agent`, branche `main`, HEAD `0d21e6a059307c7e640ebfa69c631922ab8b233d`, sans modifications suivies ou non suivies. Il contient un commit après `83eef741` : confirmations Plannotator Telegram. Des fichiers ignorés existent et doivent être inventoriés avant retrait éventuel du checkout Mac, sans les recopier aveuglément.
- Quatre fichiers actifs liés à Plannotator correspondent au HEAD `0d21e6a059`, pas à leur version `83eef741`. Le nom de la release ne prouve donc pas l'intégrité du contenu courant. La comparaison complète des fichiers suivis et des fichiers additionnels est un prérequis, sans lire ni exposer les secrets.
- `/root/c/agents` est un autre checkout Git : deux fichiers du skill `plannotator-telegram` sont modifiés et doivent être préservés. Le timer `hermes-runtime-restic-backup.timer` est actif ; sa couverture doit être vérifiée face aux bases présentes, y compris celles introduites par #842.

### État de la préparation #885

Le 13 novembre 2026, un checkout distinct a été créé sur Hyacinth à `/root/c/hermes-agent-source`, depuis le fork Gitea avec l'identité SSH existante `host.tailnet.example` et sans agent SSH du Mac. Son `main` est à `0d21e6a059307c7e640ebfa69c631922ab8b233d` ; `git fsck --connectivity-only --no-reflogs` réussit. Le service continue d'utiliser la release existante. L'identité SSH de workspace est liée au compte utilisateur et donne un accès large aux dépôts de ce compte ; elle ne doit pas être confondue avec le jeton API `gitea-workspace` stocké dans 1Password, dont le déploiement sur les autres hosts reste à réaliser.

Une comparaison par contenu, liens et bit exécutable des 15 092 chemins suivis du checkout Mac avec la release active relève quatre différences : la documentation et un test Telegram du commit `0d21e` sont absents ; `tests/gateway/test_plannotator_callbacks.py` correspond au commit antérieur `83eef` ; `scripts/tests/test-install-ps1-stage-protocol.ps1` est identique au checkout Hyacinth ; sa différence avec le Mac et les blobs Git correspond à des fins de ligne CRLF configurées par les attributs Git. Huit autres fichiers hors environnements/caches sont présents : six métadonnées `hermes_agent.egg-info`, un manifeste `.infra-prepared.json` et un fichier sous `ui-tui`. Ces résultats ne certifient pas les fichiers exclus ni les données runtime. Le timer de sauvegarde est actif. Une restauration isolée du snapshot Hermes `71060fc3` a vérifié le manifeste de 337 fichiers et l'intégrité des quatre bases SQLite ; le répertoire temporaire a été nettoyé. Le premier essai avait choisi un snapshot Plannotator : deux options `--tag` distinctes étaient interprétées comme des alternatives ; la recette utilise désormais le filtre combiné `hyacinth,hermes-gateway`. La couverture des données et skills reste à rapprocher de l'état réel et de #846.

### Cible

Un checkout Git durable du fork personnel sur Hyacinth, distinct de la release active et du runtime de données. Y conserver l'historique complet, `main` et les remotes utiles, puis préparer chaque mise à jour et ses tests sur Hyacinth. Publier des releases épinglées, avec venv et retour arrière, depuis ce checkout. Aucune copie du Mac ne doit rester nécessaire au déploiement ; les données et credentials restent sous leur propriété existante. La convergence ne supprime pas automatiquement le checkout Mac.

### Étapes à préparer avant activation

1. Relever les références Git locales et distantes, la disponibilité des objets, les fichiers non suivis/ignorés utiles et l'accès Git autonome depuis Hyacinth, sans afficher de secrets.
2. Comparer intégralement la release active au pin et au HEAD du fork : fichiers suivis, ajouts, suppressions, modes et liens. Préserver les écarts spécifiques à la machine et qualifier les actifs construits.
3. Préparer un checkout séparé sur Hyacinth avec tous les changements utiles du Mac ; vérifier intégrité Git, remote, branche, commit et différences. Ne jamais remplacer le lien du service en place ni écraser `agents`.
4. Adapter les scripts et le skill Hermes : aucune source ou configuration runtime venant du Mac pour les futures mises à jour ; éviter le mécanisme existant d'extraction en place. Construire et tester une release isolée ; conserver l'état live effectif et son venv comme retour arrière.
5. Vérifier backup et restauration isolée de toutes les bases et données ; inventorier les sessions ou tâches actives, préparer l'arrêt planifié, le redémarrage et la vérification Telegram/Clover/Plannotator. Toute activation doit cibler précisément la release revue.
6. Après preuve utilisateur et sauvegarde, seulement envisager le retrait de la copie Mac et vérifier qu'aucun autre outil n'en dépend.

L'upstream publie des versions plus récentes que 0.21.5 : ne pas confondre déplacement du checkout, conservation des changements locaux et upgrade upstream. Étudier une mise à jour séparément après convergence. Voir [releases officielles](https://github.com/NousResearch/hermes-agent/releases) et [procédure d'upgrade #842](../../hosts/hyacinth/services/hermes-gateway/upgrade/README.md).

## Aster : deux usages à maintenir distincts

Le CT112 est durable. Le pilote MimiRelation est un checkout Git initialisé par bundle, encore présent mais non canonique et non sauvegardé ; Jasmine est la référence de MimiRelation. L'ancien `ai-worker` synchronise des ressources Pi depuis Marigold et copie certains projets dans des runs. Son timer `oss-observatory-github-stars.timer` est actif et un run correspondant existe. D'autres runs existent également : ne pas les supprimer ni en déduire qu'ils sont inutilisés.

Cible : ajouter un espace de développement distant durable utilisant les principes Jasmine et, quand disponible, les outils #862 ; inventorier l'ancien worker, ses sources, credentials, timers, résultats et consommateurs avant de convertir chaque tâche. Une copie de travail par job peut rester utile, mais sa source et ses résultats doivent être autonomes et durables si le job l'exige. Ne pas migrer MimiRelation de Jasmine vers Aster par accident. Revoir README/runbook et retirements seulement après preuve de fonctionnement et sauvegarde.

## Orchid

Orchid est un téléphone cible d'automatisation ; le script Termux installe SSH/tmux et configure le démarrage, manuellement à l'amorçage ou via SSH ensuite. L'app ADB personnalisée est construite depuis un fork épinglé puis installée par ADB. `deployed` est le classement proposé pour le workload d'automatisation du téléphone : il décrit l'absence de workspace identifié sur Orchid, sans préjuger du lieu de développement de son fork. Pour les futurs builds Android, adapter la procédure vers Lavender selon la politique courante, sans installer d'APK pendant cette revue.

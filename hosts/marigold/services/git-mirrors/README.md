# Miroirs Git légers sur Marigold

Ce service remplace le LaunchAgent spécifique à MimiRelation. Un seul job macOS parcourt récursivement `~/mirrors` et récupère les changements des dépôts bare `*.git` configurés avec `remote.origin.mirror=true` et le refspec complet `+refs/*:refs/*`. Il ignore les liens symboliques et les dossiers cachés, puis arrête le parcours dans chaque dépôt. Un dossier ordinaire ou un checkout n’est jamais converti en miroir. Les dépôts shallow/partiels ou utilisant un autre magasin d’objets sont refusés par contrôle rapide de configuration. Aucun clone automatique n’est effectué.

Configuration versionnée : `config.json` (racine, intervalle de 3 600 secondes, délai maximal de 60 secondes par commande Git). Le modèle `launchagent.plist` est rendu par `sync.py install` avec les chemins locaux de Python, du script et des logs. La commande désactive l’ancien job MimiRelation sous son verrou et conserve son ancien plist dans l’état du nouveau service. L’ancienne tâche ne peut donc pas revenir au prochain login.

```sh
just git-mirrors           # plan, découverte sans mutation
just git-mirrors sync      # synchronisation immédiate
just git-mirrors install   # installation/remplacement du LaunchAgent
just git-mirrors status    # dernier résultat
```

Pour inclure un nouveau dépôt, créer explicitement un `git clone --mirror` sous `~/mirrors/<propriétaire>/<dépôt>.git`. Sa prochaine découverte est automatique ; aucune tâche supplémentaire n’est nécessaire. Réexaminer aussi les dépendances de l’inventaire lorsqu’une nouvelle origine est ajoutée.

Chaque passage traite les dépôts successivement : contrôle rapide de leur configuration, désactivation du push accidentel, puis `git fetch --quiet --atomic --prune --no-recurse-submodules origin`. Seuls les nouveaux objets sont transférés. Les mises à jour de références d’un fetch sont atomiques ; les suppressions et réécritures faites sur l’origine sont suivies. Aucun état antérieur n’est sauvegardé par ce job. Aucun Restic, fsck complet, parcours des objets ou checkout n’est exécuté. Les hooks et la maintenance Git automatique sont désactivés pour ce passage.

Un verrou interdit deux exécutions simultanées. Un échec ou un timeout est enregistré pour le dépôt concerné et le parcours continue ; le job termine en échec si un dépôt n’a pas pu être synchronisé. Un timeout termine également le groupe des processus Git/SSH. Les URLs, credentials et erreurs distantes brutes ne sont pas écrits dans les logs.

Le LaunchAgent `com.jeremiealcaraz.git-mirrors` démarre à intervalle de 3 600 secondes dans la session macOS ouverte. `RunAtLoad` est faux. Le Mac doit être éveillé et l’authentification disponible sans interaction. Les passages manqués pendant la veille ne garantissent pas de rattrapage immédiat. Aucun processus ne reste actif entre deux passages. Un miroir inchangé ne nécessite que les contrôles de configuration et l’échange réseau Git.

État : `~/.local/state/infra/git-mirrors/last-run.json`. Logs : `~/.local/log/git-mirrors/{sync,error}.log`. Les sauvegardes historiques MimiRelation restent sous `~/.local/state/infra/mimirelation-git-mirror` et dans Restic ; ce service ne les supprime pas et n’ajoute aucune sauvegarde horaire. Les anciennes commandes `mimirelation-git-mirror sync/install` redirigent vers ce service.

Ce miroir protège les objets et références Git publiés, pas les modifications non poussées, bases applicatives, métadonnées Gitea, payloads LFS ou dépôts des sous-modules. Les sauvegardes de Gitea, du workspace Jasmine et de PocketBase restent distinctes.

Références : `git help clone` (`--mirror`), `git help fetch` (`--atomic`, `--prune`, `--no-recurse-submodules`), `man 5 launchd.plist` (`StartInterval`, `RunAtLoad`).

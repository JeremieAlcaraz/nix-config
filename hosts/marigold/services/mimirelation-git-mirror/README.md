# Miroir Git MimiRelation sur Marigold

> Depuis la généralisation du 31 octobre 2026, la synchronisation active est gérée par [`../git-mirrors/`](../git-mirrors/README.md) : tous les miroirs sous `~/mirrors`, un seul LaunchAgent horaire, sans Restic ni vérification exhaustive à chaque passage. Le LaunchAgent spécifique ci-dessous est retiré ; les sections suivantes conservent l’historique des protections et preuves déjà réalisées. `sync` et `install` redirigent vers le service générique ; les snapshots existants restent restaurables explicitement.

Le retrait autorisé de l’ancien checkout `~/code/mimirelation` se fait avec `retirement.py retire`, après comparaison des références, objets, configuration et données ignorées avec la conservation dont la restauration a déjà été vérifiée. Le script refuse les modifications non conservées, les fichiers ouverts, un Git encore partagé avec l’expérimentation et tout rejeu d’un retrait journalisé. Reçu séparé : `retirement/deletion.json`. Les sauvegardes historiques et l’expérimentation autonome restent conservées. Retrait terminé le 31 octobre à 16:55 UTC : **80 565 886 octets de fichiers supprimés**, reçu en phase `complete`. Les deux shells inactifs qui utilisaient le dossier comme répertoire courant restent ouverts ; `cd ~` permet de les replacer dans un dossier existant. — infra#858

Le Mac conserve un dépôt Git complet dans `~/mirrors/jeremiealcaraz/mimirelation.git`. Il contient les objets, branches et tags annoncés par Gitea, sans dossier de travail, dépendances ou builds non suivis. Il sert à recréer un checkout même lorsque Gitea est indisponible.

```sh
just mimirelation-git-mirror            # plan offline
just mimirelation-git-mirror sync
just mimirelation-git-mirror verify
just mimirelation-git-mirror restore
just mimirelation-git-mirror install    # après preuve de restauration
```

Le LaunchAgent `com.jeremiealcaraz.mimirelation-git-mirror` lance `sync` à un intervalle de **3 600 secondes**, dans la session macOS connectée. Ce n’est pas une synchronisation à chaque commit ou push : seuls les changements déjà publiés sur Gitea peuvent être récupérés au prochain passage. Le Mac doit être éveillé et avoir accès à Gitea et au dépôt de sauvegarde distant. Le job ne lance pas de synchronisation immédiate à son chargement (`RunAtLoad: false`). Il ne réveille pas le Mac ; cet intervalle ne garantit pas un rattrapage immédiat des passages manqués pendant la veille.

Chaque passage sauvegarde d’abord l’ancien état, exécute `git fetch --prune origin`, vérifie les références et les objets, puis sauvegarde le résultat validé. Seuls les nouveaux objets sont transférés par Git ; aucun checkout, dépendance ou build n’est créé. Le miroir suit aussi les branches et tags supprimés sur Gitea, dont les états précédents restent protégés par les snapshots.

Les credentials restent dans la configuration SSH et dans la référence Restic déjà installée ; aucune clé ou valeur n’est copiée. L’auth SSH automatique peut nécessiter un agent déverrouillé ; un échec est visible dans `~/.local/log/mimirelation-git-mirror/error.log` et n’est pas considéré comme une synchronisation réussie. Le reçu `last-sync.json` conserve l’heure du dernier succès complet. Pour déclencher une synchronisation immédiatement : `just mimirelation-git-mirror sync` depuis ce dépôt.

## Intégrité et historique

Le remote de lecture est fixé à `jeremiealcaraz/mimirelation.git` sur Gitea ; le push URL est volontairement inutilisable. `sync` ne pousse jamais et vérifie le remote, les objets complets, les références annoncées et `git fsck --full --strict`. Les dépôts partiels, shallow ou avec alternates sont refusés. La présence de sous-modules ou de pointeurs Git LFS refuse la preuve de complétude en attendant une prise en charge spécifique.

Avant chaque fetch d’un miroir existant, un snapshot Restic conserve ses anciennes références. Un second snapshot protège le résultat validé. Les suppressions et réécritures de branches dans Gitea peuvent donc être retrouvées dans l’historique. Le tag dédié est `mimirelation-git-mirror`, dans le dépôt chiffré existant `rclone:gdrive_backup:marigold-essentials`. Ce gestionnaire ne prune aucun snapshot ; la politique générale du dépôt conserve 7 versions quotidiennes, 4 hebdomadaires et 12 mensuelles. Ne pas lancer de prune sans tenir compte de ce tag.

Le miroir est hors du périmètre `~/c` de la sauvegarde générale : la couverture est assurée explicitement par les deux sauvegardes du gestionnaire, sans exclusions de fichiers Git. Un verrou local protège synchronisation et test de restauration. Le reçu du dernier succès est `~/.local/state/infra/mimirelation-git-mirror/last-sync.json` ; une opération échouée ne le remplace pas.

`restore` récupère un snapshot dans un répertoire temporaire, vérifie tous ses objets et références, le recopie sans hardlinks ni alternates et crée un checkout propre contenant `package.json`. Il ne contacte pas Gitea, n’installe aucune dépendance et ne remplace aucun projet existant. Preuve : `restore-proof.json` dans le même dossier d’état. L’option `--snapshot <id>` permet de sélectionner une version ; le test exige actuellement qu’elle corresponde aux références du miroir courant. Les snapshots pris avant le déplacement du 31 octobre depuis `~/c-mirrors/jeremiealcaraz/mimirelation.git` sont aussi reconnus ; une restauration ambiguë contenant les deux emplacements est refusée.

Ce miroir ne contient ni travail non poussé, ni bases PocketBase, ni configuration ou issues Gitea. Le workspace Jasmine et PocketBase ont leurs sauvegardes propres. La sauvegarde du serveur Gitea reste une protection complémentaire, hors de cette preuve Git.

## Vérification réelle du 30 octobre 2026

- 1 référence publiée, 1 658 objets Git ; environ 3,3 Mo de données de miroir lors de la création.
- Snapshot `1b634cd6` puis restauration indépendante complète réussie.
- Aucun LFS ni sous-module observé dans l’historique vérifié.
- Le checkout historique `~/code/mimirelation` reste présent ; le miroir n’est pas un lieu de développement.

## Déplacement dans `~/mirrors` — 31 octobre 2026

Le miroir a été déplacé depuis `~/c-mirrors/jeremiealcaraz/mimirelation.git` vers `~/mirrors/jeremiealcaraz/mimirelation.git`, avec synchronisation automatique suspendue pendant l’opération et même verrou que les commandes de gestion. Aucun lien de compatibilité ne recrée l’ancien chemin. Le gestionnaire refuse un clonage implicite si seul l’ancien emplacement existe encore.

Le contrôle de déplacement compare les empreintes des fichiers Git et les références, restaure un snapshot historique de l’ancien chemin, effectue une nouvelle synchronisation et restaure son snapshot avant de réinstaller le LaunchAgent horaire. Reçu local : `~/.local/state/infra/mimirelation-git-mirror/relocation.json`. L’inventaire Marigold déclare le nouvel emplacement. L’historique complet demeure conservé ; l’espace évolue avec les objets publiés sur Gitea, sans dépendances ou builds locaux.

## Conservation de l’ancien checkout — 31 octobre 2026

`~/code/mimirelation` est encore un checkout éditable, distinct du miroir bare. Jusqu’à la séparation décrite ci-dessous, son dossier `.git` était aussi le répertoire Git commun du worktree `~/code/mimirelation-pi-engine`. Le miroir n’impose pas un verrou physique sur les fichiers : son gestionnaire actualise les objets localement, et son URL de push inutilisable évite les pushes accidentels vers Gitea.

Le gestionnaire de conservation est séparé du fetch miroir :

```sh
python3 hosts/marigold/services/mimirelation-git-mirror/retirement.py plan
python3 hosts/marigold/services/mimirelation-git-mirror/retirement.py status
# preserve est réservé à la première opération ; un reçu ou essai existant refuse son rejeu.
```

`preserve` recopie tout le dossier Git, y compris les objets locaux et les métadonnées de worktrees, et les fichiers ignorés hors dépendances/builds. Il vérifie les références et objets, la stabilité des sources, les empreintes des fichiers et l’intégrité SQLite, puis sauvegarde avec le tag Restic `mimirelation-retirement` dans le dépôt chiffré Marigold. La restauration doit restituer les mêmes empreintes, références et objets ; aucun fichier de l’ancien checkout ni du worktree Pi n’est supprimé par ce gestionnaire. Une copie restaurée des métadonnées ne rétablit pas automatiquement les fichiers non committés du worktree Pi, conservé séparément et inchangé.

Preuve réelle : snapshot `096e20f31c5a499cae4377c975329a4a60e3af2edc92c481fadae9fc9442c256`, **245 références, 1 757 objets, deux bases SQLite**, restauration vérifiée. La conservation locale représente environ 74 Mo, en supplément du miroir publié. Reçu : `~/.local/state/infra/mimirelation-git-mirror/retirement/receipt.json` ; données et manifeste sous le dossier daté référencé dans ce reçu. Cette conservation ne doit pas être écrasée par une synchronisation avec Gitea.

Après restauration vérifiée, les deux dossiers `node_modules` de l’ancien checkout ont été retirés séparément : **649 672 552 octets de fichiers**, hors liens symboliques. Les vérifications ont confirmé l’absence de fichiers ouverts dans ces dossiers, la propreté du checkout et les mêmes références et modifications du worktree Pi avant/après. Reçu : `dependency-cleanup.json` à côté du reçu de conservation. Le code et les fichiers PocketBase d’origine restent présents. Le retrait complet de l’ancien checkout reste une décision distincte de la séparation Git ci-dessous ; le miroir est conservé dans `~/mirrors`.

## Expérimentation Pi devenue autonome — 31 octobre 2026

`detach-engine.py` a remplacé le gitfile partagé de `~/code/mimirelation-pi-engine` par son propre dossier `.git`, sans déplacer ses fichiers de travail ni redémarrer ses processus. La branche `pi-engine-test`, les références et tous les objets Git, la configuration locale, l’index et les modifications committées/non committées ont été conservés. Aucun checkout/reset/clean, nouvelle branche ou push n’a été exécuté. Les métadonnées d’enregistrement dans l’ancien parent ont été déplacées dans le dossier de conservation, sans suppression des fichiers de l’expérimentation.

Avant la bascule : snapshot chiffré `37a79e3b2865f667ad1120d031e63577d33dc3fad1d7240529231c9bc0bdf440`, puis restauration indépendante et comparaison du Git, de l’index et des **346 fichiers hors dépendances/builds**. Après bascule : `git fsck --full --strict`, mêmes empreintes et diffs, Git commun désormais `~/code/mimirelation-pi-engine/.git`, un seul worktree enregistré dans chaque dépôt. Les neuf processus observés restent vivants ; la démo écoute toujours sur le port 8791. Cette vérification ne remplace pas une recette fonctionnelle exhaustive de l’expérimentation.

```sh
python3 hosts/marigold/services/mimirelation-git-mirror/detach-engine.py status
```

Reçu : `~/.local/state/infra/mimirelation-git-mirror/engine-detach/receipt.json`. `plan` est sans mutation ; un reçu ou essai existant refuse tout rejeu de `apply`. Les dépendances et builds de l’expérimentation restent en place ; sa sauvegarde de séparation n’inclut pas d’éventuelles données runtime situées hors de son dossier. L’ancien checkout et le miroir ne sont pas supprimés par ce gestionnaire. Le sélecteur Raycast est suivi séparément dans [dotfiles#168](https://host.tailnet.example/jeremiealcaraz/dotfiles/issues/168).

Le choix retenu est de conserver le miroir Mac léger pour une récupération locale hors ligne, en complément des sauvegardes serveur. Le 31 octobre, les unités de sauvegarde Gitea/Dandelion, du workspace Jasmine et de PocketBase ont chacune un dernier résultat `success` et un timer actif. Ces résultats de service ne constituent pas un nouveau test de restauration de chaque dernier snapshot.

Source de la sémantique `--mirror` : [documentation officielle Git](https://git-scm.com/docs/git-clone.html). La rétention historique est nécessaire car un fetch miroir suit aussi les réécritures de références.

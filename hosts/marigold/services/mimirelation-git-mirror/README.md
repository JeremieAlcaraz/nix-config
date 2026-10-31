# Miroir Git MimiRelation sur Marigold — infra#858

Le Mac conserve un dépôt Git complet dans `~/c-mirrors/jeremiealcaraz/mimirelation.git`. Il contient les objets, branches et tags annoncés par Gitea, sans dossier de travail, dépendances ou builds non suivis. Il sert à recréer un checkout même lorsque Gitea est indisponible.

```sh
just mimirelation-git-mirror            # plan offline
just mimirelation-git-mirror sync
just mimirelation-git-mirror verify
just mimirelation-git-mirror restore
just mimirelation-git-mirror install    # après preuve de restauration
```

Le LaunchAgent `com.jeremiealcaraz.mimirelation-git-mirror` lance `sync` toutes les heures lorsque le Mac est éveillé. Les credentials restent dans la configuration SSH et dans la référence Restic déjà installée ; aucune clé ou valeur n’est copiée. L’auth SSH automatique peut nécessiter un agent déverrouillé ; un échec est visible dans `~/.local/log/mimirelation-git-mirror/error.log` et n’est pas considéré comme une synchronisation réussie.

## Intégrité et historique

Le remote de lecture est fixé à `jeremiealcaraz/mimirelation.git` sur Gitea ; le push URL est volontairement inutilisable. `sync` ne pousse jamais et vérifie le remote, les objets complets, les références annoncées et `git fsck --full --strict`. Les dépôts partiels, shallow ou avec alternates sont refusés. La présence de sous-modules ou de pointeurs Git LFS refuse la preuve de complétude en attendant une prise en charge spécifique.

Avant chaque fetch d’un miroir existant, un snapshot Restic conserve ses anciennes références. Un second snapshot protège le résultat validé. Les suppressions et réécritures de branches dans Gitea peuvent donc être retrouvées dans l’historique. Le tag dédié est `mimirelation-git-mirror`, dans le dépôt chiffré existant `rclone:gdrive_backup:marigold-essentials`. Ce gestionnaire ne prune aucun snapshot ; la politique générale du dépôt conserve 7 versions quotidiennes, 4 hebdomadaires et 12 mensuelles. Ne pas lancer de prune sans tenir compte de ce tag.

Le miroir est hors du périmètre `~/c` de la sauvegarde générale : la couverture est assurée explicitement par les deux sauvegardes du gestionnaire, sans exclusions de fichiers Git. Un verrou local protège synchronisation et test de restauration. Le reçu du dernier succès est `~/.local/state/infra/mimirelation-git-mirror/last-sync.json` ; une opération échouée ne le remplace pas.

`restore` récupère un snapshot dans un répertoire temporaire, vérifie tous ses objets et références, le recopie sans hardlinks ni alternates et crée un checkout propre contenant `package.json`. Il ne contacte pas Gitea, n’installe aucune dépendance et ne remplace aucun projet existant. Preuve : `restore-proof.json` dans le même dossier d’état. L’option `--snapshot <id>` permet de sélectionner une version ; le test exige actuellement qu’elle corresponde aux références du miroir courant.

Ce miroir ne contient ni travail non poussé, ni bases PocketBase, ni configuration ou issues Gitea. Le workspace Jasmine et PocketBase ont leurs sauvegardes propres. La sauvegarde du serveur Gitea reste une protection complémentaire, hors de cette preuve Git.

## Vérification réelle du 30 octobre 2026

- 1 référence publiée, 1 658 objets Git ; environ 3,3 Mo de données de miroir lors de la création.
- Snapshot `1b634cd6` puis restauration indépendante complète réussie.
- Aucun LFS ni sous-module observé dans l’historique vérifié.
- Le checkout historique `~/code/mimirelation` reste présent ; le miroir n’est pas un lieu de développement.

Source de la sémantique `--mirror` : [documentation officielle Git](https://git-scm.com/docs/git-clone.html). La rétention historique est nécessaire car un fetch miroir suit aussi les réécritures de références.

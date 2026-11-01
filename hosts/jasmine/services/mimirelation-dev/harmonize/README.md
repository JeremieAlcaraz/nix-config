# Harmonisation MimiRelation — infra#858

## État et commandes

Le service utilise `/srv/mimirelation-dev/repo`. La session TUIOS `mimirelation` conserve l’identifiant `85d05527-c2fa-4fbe-b97a-e4dcb86e577c` et ses cinq fenêtres. Les outils sont sous `/opt/infra/mimirelation-dev` ; les anciens chemins sont des liens de compatibilité pour les processus existants, sans duplication de fichiers.

```sh
mimirelation                          # depuis le Mac
just mimirelation-workspace           # plan offline
just mimirelation-workspace status
just mimirelation-workspace check
just mimirelation-workspace backup-verify
python3 hosts/jasmine/services/mimirelation-dev/harmonize/access.py install
```

Le gestionnaire refuse un nouvel apply dès qu’un journal existe. Les mutations apply/finish/rollback exigent le SHA256 exact du graphe de sources affiché par dry-run. Les étapes historiques #856 conservent leurs plans et empreintes ; elles ne doivent pas être réutilisées pour gérer les chemins #858.

## Sauvegarde active

La configuration active est `config.json` dans ce dossier ; le moteur éprouvé reste `../backup/workspace-backup.py`, copié sous `/opt/infra/mimirelation-dev/workspace-backup/`. Le timer `mimirelation-workspace-backup.timer` tourne toutes les 30 minutes. Tag Restic `mimirelation-workspace`, état sous `/var/lib/mimirelation-workspace-backup`, rétention 7 jours/4 semaines. Les snapshots historiques `jasmine-workspace` restent conservés indépendamment.

Git, fichiers non committés, conversations et profil Pi sont couverts ; dépendances, builds, credentials et bases applicatives sont exclus. `backup-verify` crée des témoins fictifs, sauvegarde, restaure temporairement et compare les empreintes, le HEAD et les exclusions sans changer le PID du service. PocketBase utilise son propre job de sauvegarde ; ne pas restaurer une base pour corriger un chemin de code.

Les processus TUIOS et son état de daemon ne sont pas inclus dans cette sauvegarde ; les conversations Pi le sont. Pour reprendre après perte de la machine : reconstruire les outils épinglés, restaurer les quatre sources du dernier snapshot (checkout canonique, expérimentation, sessions et profil) dans une zone d’examen puis sur les chemins déclarés après validation, réinstaller les dépendances depuis le lock et ouvrir une nouvelle session TUIOS. Les références de credentials doivent être rétablies via leur gestion sécurisée habituelle.

## Déroulé réel et incident contrôlé

Le 30 octobre 2026 : restauration préalable `388106ed` vérifiée ; migration des chemins puis refus de la commande CLI de renommage TUIOS. Journal arrêté en `paths-moved`, sans rejeu. Le service a été remis en route depuis les fichiers déjà installés, puis le nom de session a été changé via le verbe documenté `tuios call rename-session` avec paramètres nommés. Session, fenêtres, code et drop-ins sécurisés contrôlés avant/après.

- Source initiale : `4e0d302f91c06d749d1bd777c0e707c3afdc4999046219a5a4cb4314ee708d5f`.
- Reprise ciblée : `22900d3699ebebb2cbf8d740f22cb1d3b0847ccde76c80c303f05b90432b58c5` ; reçus préservés dans le journal.
- Correction du contrôle d’accès : vérifier depuis le namespace de montage réel du service (`nsenter`), car `.git` est masqué par systemd dans ce namespace. Les profils et conversations restent root-only.
- Restauration sur les nouveaux chemins : snapshot `21471bc4`, 368 fichiers ; Git, témoin non committé et exclusions vérifiés ; nouveau timer activé, ancien timer désactivé.

Le statut final et la preuve navigateur doivent être relus dans le journal ; une santé HTTP ne remplace pas un postflight navigateur authentifié.

## Retour arrière explicite

`rollback --expected-source-sha256 <hash>` est réservé à une migration en phase contrôlée `awaiting-backup-and-browser` ou `complete`. Il arrête le service, remet les répertoires et fichiers précédents, renomme la session, recharge systemd et réactive l’ancien timer. Il ne touche pas aux bases. Les liens inverses préservent les chemins connus par les processus ouverts après la migration.

Une phase partielle exige inspection du journal et des fichiers ; aucun rollback ou replay automatique. Le retour arrière des réglages Mac/TUIOS et du profil Fish doit ensuite être explicite, à partir de la déclaration précédente : le rollback runtime ne prétend pas restaurer ces réglages locaux.

## Anciennes copies

`~/code/mimirelation` sur le Mac a été supprimé le 31 octobre après autorisation et comparaison finale avec sa conservation restaurée. `/srv/mimirelation/repo` sur Jasmine reste présent. L’examen du 30 octobre a trouvé 245 références locales Mac, dont **35 checkpoints Pi dont les objets sont absents de Gitea et du miroir Mac**. Le 31 octobre, l’ensemble du dossier Git et les fichiers locaux hors dépendances/builds ont été conservés séparément : snapshot Restic `096e20f3`, restauration et empreintes vérifiées, 245 références et 1 757 objets restitués, deux bases SQLite intègres. La copie locale de conservation représente environ 74 Mo. Les fichiers PocketBase historiques sont conservés dans cette sauvegarde ; leur copie dans l’ancien checkout Mac a été retirée avec celui-ci. Cette preuve protège leur contenu sans établir leur équivalence avec les données de production sur Jasmine.

Les deux dossiers de dépendances de l’ancien checkout Mac ont ensuite été retirés : environ 650 Mo de fichiers, sans modification des références Git ni du travail non committé du worktree Pi. **La séparation de `~/code/mimirelation-pi-engine` est désormais terminée** : Git propre au dossier, même branche `pi-engine-test`, index, références, objets et 346 fichiers hors dépendances/builds inchangés. Snapshot `37a79e3b`, restauration vérifiée avant bascule ; les neuf processus locaux restent vivants et la démo écoute sur 8791. L’ancien checkout ne sert plus de parent Git et son retrait est terminé : environ 80,6 Mo de fichiers supprimés, références/objets/configuration et données locales comparés à la conservation. Reçu : `retirement/deletion.json`, phase `complete`. Le miroir Git léger reste dans `~/mirrors/jeremiealcaraz/mimirelation.git`, désormais synchronisé par le job générique `git-mirrors` sans Restic horaire. Procédure et preuves : `hosts/marigold/services/mimirelation-git-mirror/README.md` ; reçus locaux sous `~/.local/state/infra/mimirelation-git-mirror/{retirement,engine-detach}/`. Le sélecteur Raycast est suivi dans [dotfiles#168](https://host.tailnet.example/jeremiealcaraz/dotfiles/issues/168).

Sur Jasmine, les 333 fichiers suivis de l’ancien miroir correspondent au Git canonique ; le seul fichier supplémentaire hors caches/dépendances est le marqueur Mutagen. Cette ancienne copie distante n’a pas été supprimée. Audit initial conservé : `~/.local/state/infra/mimirelation-dev/retirement-audit.json` ; détail des fichiers ignorés avant nettoyage : `retirement-ignored-summary.json`.

Le déplacement ultérieur de l’expérimentation #121 vers `/srv/mimirelation-dev/mimirelation.pi-engine` est documenté dans [`../experiment/README.md`](../experiment/README.md). Cette quatrième source est ajoutée à la sauvegarde actuelle ; aucun journal de migration historique n’a été rejoué. Le contrôleur Mutagen reste retiré ; aucun rollback n’autorise sa reprise implicite.

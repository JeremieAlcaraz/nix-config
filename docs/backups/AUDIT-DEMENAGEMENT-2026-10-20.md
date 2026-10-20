# Audit des sauvegardes avant déménagement — 20 octobre 2026

## Verdict

**Les données des 25 hosts actifs sauvegardés et accessibles ont des snapshots récents et des dépôts Restic structurellement sains. En revanche, toutes les machines ne sont pas sauvegardées intégralement : aucun PBS ni job Proxmox n'est configuré, Browallia n'a pas de backup applicatif et plusieurs limites restent ouvertes.**

Audit réalisé entre 06:46 et 06:58 CEST depuis Marigold. Aucun backup déclenché, restore, prune, unlock, déploiement, redémarrage ou changement de configuration runtime. Les timers existants ont continué à fonctionner. Aucun secret affiché ou ajouté au dépôt.

## Méthode et niveau de preuve

- Inventaires `hosts/*/inventory.yaml`, configurations de backup, runbooks et index générés comparés au runtime.
- API Proxmox : nodes, ressources, jobs de backup et contenu `backup` des storages `local` des quatre nodes.
- Rapport existant `backup-weekly-report --stdout` consulté sur Myosotis, sans envoi.
- Sur chaque host sauvegardé accessible : lecture des snapshots **sur le dépôt distant réel**, pas seulement des fichiers locaux de succès ; état des timers/services contrôlé pour les 24 hosts Linux.
- **25 dépôts contrôlés avec `restic check --no-lock` : 25 succès**. Les 23 premiers ont renvoyé le marqueur `no errors were found` et le code 0 ; Dandelion et Mimosa ont également terminé au code 0 sans erreur.
- Les accès SSH classiques refusant leur vérification de clé ont été remplacés par le transport Tailscale SSH existant, sans désactiver la vérification ni modifier `known_hosts`.

Limite essentielle : `restic check` sans `--read-data` vérifie la structure, les index et les arbres ; **il ne relit pas intégralement les blocs de données et ne prouve pas qu'une application redémarrera après restauration**. Aucun nouveau restore isolé ni exercice de reconstruction complète n'a été effectué pendant cet audit. Les certifications historiques des runbooks ne sont pas une preuve de restore d'un snapshot d'aujourd'hui.

Documentation primaire : [Restic — Checking integrity and consistency](https://restic.readthedocs.io/en/stable/045_working_with_repos.html#checking-integrity-and-consistency).

## Architecture réellement utilisée

- **Restic chiffré sur Google Drive, transport rclone**, principalement des données applicatives cohérentes, pas des images disque de VM/CT.
- Backups quotidiens, généralement rétention `7 daily` ; les applications Mimi ajoutent `4 weekly` ; Hermes déclare `7 daily / 8 weekly / 12 monthly` ; Gitea `7 daily / 4 weekly / 6 monthly` ; Marigold `7 daily / 4 weekly / 12 monthly`.
- Pour reconstruire : déclarations Git + secrets récupérables + réinstallation/provisioning + restauration du dépôt applicatif. Cette chaîne complète n'est pas certifiée par le présent audit.
- Ancien PBS sur Poppy retiré sans remplacement, conformément aux runbooks Daisy et à `INVENTORY.md`.
- Les quatre nodes PVE sont en ligne : Crocus, Daisy, Iris et Muscari.
- L'API cluster retourne **zéro job de backup** ; les ressources de stockage ne montrent aucun PBS ; les quatre storages `local` retournent **zéro archive de backup**. Cela ne démontre pas l'absence d'une copie externe non déclarée, mais aucune protection image-machine active n'a été trouvée dans le cluster.

## Snapshots distants vérifiés

Heures en **CEST (UTC+2)**. Les timers Linux ci-dessous sont actifs et activés ; dernier résultat de service `success`, code 0. Tous les dépôts de cette table ont passé le contrôle structurel.

| Host | Données | Dernier snapshot observé | ID court |
|---|---|---|---|
| calendula | MimiRemind | 20/10 03:16 | `a569ae79` |
| clover | CLIProxyAPI config/auth | 20/10 03:37 | `63aa8d89` |
| bellflower | Matrix Google Messages | 20/10 04:00 | `fccde47a` |
| fuchsia | Matrix Meta | 20/10 04:14 | `ae68eb67` |
| carnation | Matrix Instagram | 20/10 04:35 | `2b239400` |
| larkspur | Matrix core | 20/10 04:57 | `f8d3408d` |
| hyacinth | Hermes runtime, DB, sessions, mémoire | 20/10 05:18 | `278a43f3` |
| lotus | Garage / S3 | 20/10 03:24 | `e6982596` |
| violet | Memos | 20/10 04:00 | `b233cd1a` |
| zinnia | Inspiration | 20/10 04:53 | `0baa8105` |
| dahlia | Imagia | 20/10 05:07 | `d05ce69a` |
| peony | Brand | 20/10 05:17 | `e4aa25a5` |
| freesia | Dashboard | 20/10 05:20 | `3a224f0e` |
| cosmos | OSS Observatory | 20/10 05:41 | `29646eab` |
| lily | Documents générés | 20/10 06:00 | `0d1d2e36` |
| primrose | cal-worker SQLite | 20/10 06:12 | `a5d4d3b9` |
| anemone | MimiFit PocketBase | 20/10 04:21 | `ca48ae73` |
| buttercup | MimiBook | 20/10 04:40 | `c40f8903` |
| jasmine | MimiRelation PocketBase | 20/10 05:08 | `dca0642a` |
| heather | MimiHome PocketBase | 20/10 06:28 | `222561d9` |
| jonquil | MimiJob PocketBase | 20/10 06:50 | `b2e7e900` |
| petunia | MimiMacro | 19/10 07:12 | `f126a8bc` |
| dandelion | Gitea fichiers + dump PostgreSQL + manifeste | 20/10 03:11 | `df76e39a` |
| mimosa | export SurrealDB + manifeste | 20/10 03:23 | `c0e87c4d` |
| marigold | `~/c`, `~/tries`, `~/Documents/branding` | 19/10 14:00 | `2edfd0a9` |

Petunia est encore dans sa fenêtre normale : prochaine exécution prévue le 20/10 vers **07:12 CEST**, après l'audit. Jonquil a exécuté son timer normalement pendant l'audit ; son nouveau snapshot a été relu ensuite.

Lily : le rapport indique 0 octet traité ; le runbook Documents autorise un backup vide tant qu'aucun artefact généré n'existe. Cela ne constitue pas une sauvegarde générale des documents personnels.

## Écarts et limites avant transport

### 1. Browallia : protection obligatoire absente

- Inventaire : `backup.required: true`, `backup.configured: false`.
- `hosts/browallia/services/browser-platform/backup/README.md` renvoie à **infra #813** pour le backup du profil scraping, `Local State`, keyring et état Broker.
- Runtime : aucune unité Restic ou backup applicatif trouvée ; seule la sauvegarde système de la base dpkg apparaît.
- **Ne pas considérer le profil navigateur et ses sessions comme protégés par les backups des autres machines.**

### 2. Pas de sauvegardes intégrales des machines

Les inventaires actifs suivants déclarent une sauvegarde non obligatoire :

- nodes PVE : `crocus`, `daisy`, `iris`, `muscari` ;
- VM : `magnolia`, `hawthorn`, `myosotis`, `acacia`, `snowdrop` ;
- CT : `aster`, `camellia`, `bluebell`, `tulip`, `lavender` ;
- machine externe : `orchid`.

La plupart déclarent `declarative-rebuild` ; Aster et Camellia n'ont pas de stratégie renseignée, Orchid déclare `external`. **Ce sont des choix déclarés, pas des preuves que toute donnée locale est reconstructible.** Les données ad hoc, configurations non versionnées, historiques de monitoring ou fichiers de travail de ces machines ne sont pas certifiés sauvegardés. Orchid n'a pas fait l'objet d'une inspection live dans cet audit.

Autres cas :

- `gardenia` / Twenty : CT arrêté volontairement, backup en pause. Dernier dépôt non relu dans cet audit : pas de démarrage ni d'extraction des credentials du CT arrêté.
- CT **102 `durable-pi-test`**, en marche sur Crocus : absent des identités first-class examinées ; aucun backup attribué/certifié. Vérifier s'il contient un travail à conserver plutôt que l'assimiler à un template malgré ses tags.
- Templates `edelweiss`, `verbena`, `seedling` : hors sauvegarde des données applicatives ; reconstruction prévue, non testée ici.
- Hosts retirés : pas de certification runtime. L'archive Whitelily doit être conservée selon son runbook ; sa date minimale de conservation arrive le 20/10 et **n'autorise aucune suppression automatique**.

### 3. Marigold : snapshots présents, prune en échec

- LaunchAgent chargé, dernier code **11**.
- Logs des 17, 18 et 19/10 : snapshot créé avec succès, puis échec du prune sur un verrou de repository attribué à Marigold/PID 113.
- Dépôt distant lisible : **73 snapshots** ; contrôle structurel réussi.
- Le verrou n'a été ni retiré ni qualifié de stale : l'absence de processus propriétaire doit être prouvée avant toute intervention.
- Périmètre Essentials : **uniquement** `~/c`, `~/tries`, `~/Documents/branding`, avec exclusions de build/cache. Il ne certifie pas Bureau, Téléchargements, le reste de Documents, Photos, `.ssh`, `.config`, Keychain ou une image système.
- Deux autres LaunchAgents locaux (`gogcli.backup`, `browser-profiles.backup`) ont un dernier code 0, mais leur contenu, leurs destinations et leurs restaurations ne sont pas certifiés par cet audit.

### 4. Monitoring vert mais incomplet / obsolète

Le rapport hebdomadaire annonce « OK », Daisy 13/13 et Crocus 6/6. Ce vert ne couvre pas toute la flotte :

- Daisy runtime : **13 lignes** dans `/etc/daisy/backup-inventory.tsv`, contre **17** dans l'artefact Git actuel. L'ancien Azalea retiré reste présent dans le runtime ; Buttercup, Jasmine, Heather, Jonquil et Petunia sont absents.
- Crocus runtime : 6 lignes ; **Hyacinth** est absent.
- Les six backups manquants du rapport ont été vérifiés directement dans cet audit et sont sains ; cela ne résout pas le trou d'alerting futur.
- Azalea est marqué conforme « contrat custom » dans le rapport malgré son retrait ; Gardenia est considéré conforme parce que volontairement en pause, pas parce qu'un nouveau snapshot existe.

### 5. Récupération indépendante du matériel non certifiée

- Les dépôts Restic Google Drive sont hors site ; le remote Git Gitea est sur Dandelion/Daisy, donc **un push seul n'est pas une copie indépendante du matériel transporté**.
- Le snapshot Gitea de 03:11 précède le commit/push réalisé pendant cette session ; le nouveau travail Git n'a pas été inclus par un nouveau backup déclenché lors de cet audit. Même réserve pour les modifications locales postérieures au snapshot Marigold d'hier.
- Les secrets durables et clés de récupération doivent être récupérables depuis **1Password**, indépendamment des CT et du Mac : mots de passe Restic, OAuth/rclone, clés age/SOPS, accès Google et récupération des applications. Leur récupération réelle depuis 1Password n'a pas été testée ; aucun secret n'a été exporté pour cet audit.
- Aucune seconde copie indépendante/offline ni stratégie 3-2-1 complète n'a été certifiée.

## Conditions recommandées avant débranchement

1. Traiter le backup manquant de Browallia (#813) et décider des données à conserver sur les machines sans backup, le CT102 et Gardenia.
2. Corriger le prune Marigold après diagnostic du verrou ; ne pas effectuer d'unlock ou de prune aveugle.
3. Converger les inventaires de monitoring et vérifier que les nouveaux backups apparaissent réellement dans alertes et rapports.
4. Vérifier la récupération des clés depuis 1Password et réaliser des restores isolés de snapshots récents, notamment Gitea, Garage, Hermes et les PocketBase critiques ; inclure des contrôles de blocs `--read-data` ou un échantillonnage explicitement borné.
5. Après gel des écritures, réaliser une dernière sauvegarde approuvée, vérifier ses IDs distants et garder une copie indépendante du lot transporté. Un audit de ce matin ne couvre pas les écritures ultérieures.

Ces recommandations **ne valent pas autorisation de mutation**. Aucun changement runtime n'a été fait pour les appliquer.

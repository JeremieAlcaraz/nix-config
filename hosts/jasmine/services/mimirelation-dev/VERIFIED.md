# Vérification du pilote Jasmine — infra#854

Résultat : terminal de développement distant validé par le propriétaire ; bascule applicative infra#856 terminée et contrôlée en HTTPS. Le runtime utilise le Git sur Jasmine et Mutagen est en pause.

## Confirmé en réel

- Pi 1.4.0, TUIOS 0.11.1 et Starship 1.27.0 installés selon la déclaration ; empreinte du binaire TUIOS et intégrité du lock Pi contrôlées.
- Session `mimirelation-dev` avec shell/Starship, fenêtre `preview` et fenêtre `pi`.
- Profil interactif commun `ops/dev-shell`, déclaré par `dev-shell.json` : Fish **3.6.0**, Starship **1.27.0**, Git/ripgrep/fd/bat/fzf/tree/htop. Installation puis seconde application et contrôle réussis (`FISH_PROFILE_OK`). Environ 30 Mo de paquets supplémentaires sur Jasmine lors de cette première installation.
- Nouveau terminal `Fish` créé dans la session existante, avec le démarrage par défaut du daemon : processus Fish et prompt `🌼 jasmine 🐟 … main … v22.23.3` confirmés par capture TUIOS. Fenêtres `preview` et `pi` conservées ; aucun redémarrage du daemon. Le terminal Bash historique est conservé.
- eza **0.23.5** installé depuis l’archive officielle Linux musl avec SHA-256 épinglé dans `ops/dev-shell/tools.json`. `ll`/`la` reprennent les options des dotfiles Zsh du Mac ; `lla` retire les exclusions. Réapplication et contrôle réussis ; fixture distante confirmant dossiers en premier, exclusions `.git`/`node_modules`, fichiers cachés et icônes Nerd Font.
- Raccourcis `c`, `cdm`, `pi`, Git et bindings fzf vérifiés ; commandes SSH Python non interactives toujours fonctionnelles. PID/état de MimiRelation identiques avant/après application du profil shell.
- Appel réel à Clover gpt-6-luna avec lecture de package.json : `JASMINE_PI_OK`.
- Deux rattachements via un pseudo-terminal TUIOS, suivis de l’arrêt du seul client de test : même identifiant de session, même PID Pi, trois fenêtres et serveur Vite toujours disponible. Aucun redémarrage du LXC ni fermeture physique du Mac dans ce test.
- Requête réelle dans le Pi interactif : lecture de package.json demandée, arrêt du seul client TUIOS de test juste après l’envoi, réponse `REMOTE_SESSION_OK` obtenue ensuite dans la session distante. La conversation reste enregistrée sur Jasmine.
- Skill temporaire sous `.pi/skills` découvert et invoqué via Pi avec confiance explicite pour ce test : `SKILLS_JASMINE_OK`. Fichier et répertoires temporaires retirés ; checkout Git propre après contrôle.
- Deux skills globaux affichés dans Pi après `/reload` : contextual-commit et read-the-damn-docs.
- `git ls-remote origin HEAD` authentifié depuis Jasmine via l’agent transféré ; aucun push ni clé privée copiée.
- `npm run test:global-search` et `npm run build` réussis dans le checkout distant.
- Frontend accessible en HTTP 200 sur le loopback Jasmine et sur le Mac à travers le tunnel.
- Inventaire strict : 50 inventaires valides ; index de flotte et matrice de reconstruction régénérés et vérifiés. Suite complète `just inventory-guardrails` réussie (code 0), y compris les fixtures offline des autres hôtes.
- Même PID/état actif du service systemd MimiRelation avant/après installation et vérifications.

## Limite de l’aperçu séparé

L’aperçu `http://127.0.0.1:5174` charge les fichiers du checkout distant. Il n’a pas l’identité fournie par Tailscale Serve à l’origine canonique : `/api/identity` renvoie 404. L’accès sécurisé aux données n’y fonctionne donc pas. Cette limite est conservée explicitement ; aucune identité injectée et aucune sécurité désactivée.

L’application complète reste disponible à `https://host.tailnet.example`, depuis le checkout Git sur Jasmine. Le plan de bascule est dans [`cutover/README.md`](cutover/README.md). Le checkout local est préservé.

## Protection du travail distant et préparation #856

- Restic hors hôte chiffré : snapshot `6b0cbc68`, tag `jasmine-workspace` ; 368 fichiers.
- Restauration isolée vérifiée : Git au HEAD attendu, fichier témoin non committé, sessions et profil Pi ; comparaison de toutes les empreintes incluses. Un fichier `.env*` fictif est absent du restore ; l’arbre restauré est contrôlé contre tous les motifs exclus, dont credentials et dépendances.
- Timer `jasmine-workspace-backup.timer` activé, toutes les 30 minutes ; aucun arrêt ou changement de PID applicatif pendant la preuve.
- Preflight réussi : 127 fichiers applicatifs identiques entre miroir et checkout, Git propre, drop-ins sécurisés inchangés, timer actif.
- Probe systemd réussi sur le LXC : code en lecture seule, cache isolé inscriptible et `.git` masqué ; PID canonique conservé.
- Bascule appliquée après restauration vérifiée du snapshot `fa99dde9` ; journal en phase `complete`, service actif sur `/srv/jasmine-pi-dev/repo`.
- Navigateur HTTPS : accueil et page People chargés avec données PocketBase, `/api/identity` en 200 avec l’en-tête client. Capture locale `/tmp/jasmine-856-browser-proof.png`.
- LaunchAgent désactivé et déchargé ; les deux sessions Mutagen homonymes sont en pause et la garde refuse `resume`. Miroir et checkout local conservés.

### Validation et suivi de la préparation

- Quatre tests dédiés passent : périmètre sauvegardé, absence effective des exclusions lors du restore et refus de réactivation des profils retirés. Ils sont inclus dans les guardrails globaux.
- Validation stricte : 50 inventaires, zéro avertissement et zéro échec ; index de flotte, dépendances et matrice vérifiés.
- `just inventory-guardrails` complet : exit 0. Rapport local : `/var/folders/83/kwyrnwtx5jdfcgv0cfryqzg00000gn/T/infra-guardrail-run.XeqV5i/results.jsonl`.
- Un verrou Git vide et sans détenteur, daté du 28 octobre, a été conservé sous `.git/index.lock.stale-20261029T095320` ; aucune modification de HEAD, aucun commit ou push.
- Transition Gitea #856 initialement partielle puis réconciliée : seul `status:in-progress` subsiste et le rapport de bascule a été publié et vérifié.


## Harmonisation infra#858 — 30 octobre 2026

- Workspace et runtime : `/srv/mimirelation-dev/repo` ; outils `/opt/infra/mimirelation-dev`. Anciens chemins conservés comme liens pour les processus déjà ouverts.
- Commande Mac `mimirelation`, alias SSH du même nom et session TUIOS `mimirelation` ; même identifiant et cinq mêmes fenêtres après migration. Deux attaches/détaches réels conservent aussi le PID Pi et le PID applicatif. Preuve locale `~/.local/state/infra/mimirelation-dev/access-proof.json`.
- Profil et sources contrôlés : `MIMIRELATION_DEV_SOURCES_OK`, `FISH_PROFILE_OK`, tunnel frontend et agent Git transféré disponibles. Le tunnel remplace sa seule connexion auxiliaire lorsqu’un socket d’agent est devenu périmé ; aucun processus distant de développement n’est fermé.
- Sauvegarde préalable restaurée `388106ed`, puis sauvegarde sur les nouveaux chemins restaurée `21471bc4` : 368 fichiers, HEAD attendu, fichier fictif non committé et exclusions vérifiés. Timer `mimirelation-workspace-backup.timer` actif, ancien timer désactivé.
- Miroir Git Mac complet créé sans checkout ; 1 référence Gitea, 1 658 objets, environ 3,3 Mo. Snapshot `1b634cd6` restauré dans un checkout indépendant. Deuxième synchronisation réussie avec snapshots avant/après ; LaunchAgent horaire installé.
- Examen préalable au retrait : checkout Mac propre, 245 références locales examinées ; 35 checkpoints `refs/pi-checkpoint-local` pointent vers des objets absents du miroir Gitea. Les références de branches publiées sont couvertes. Le 31 octobre, conservation et restauration indépendante de tout le Git local et des fichiers ignorés hors dépendances/builds : snapshot chiffré `096e20f3`, 245 références, 1 757 objets, deux bases SQLite intègres. Les deux dossiers node_modules historiques ont ensuite été retirés (649 672 552 octets de fichiers), sans modification des références ni du travail du worktree Pi. Le checkout historique a ensuite été supprimé après autorisation et comparaison finale avec la conservation restaurée (80 565 886 octets de fichiers ; reçu `retirement/deletion.json`, phase `complete`). `mimirelation-pi-engine` avait été rendu autonome sans déplacement de ses fichiers de travail : propre `.git`, branche/index/diffs/références/objets conservés, 346 fichiers hors dépendances/builds identiques, neuf processus encore vivants et port 8791 en écoute. Snapshot préalable `37a79e3b` restauré et vérifié avant bascule ; l’expérimentation reste conservée. Le miroir publié reste dans `~/mirrors/jeremiealcaraz/mimirelation.git`, sous le job générique `git-mirrors` sans Restic horaire. Reçus : `~/.local/state/infra/mimirelation-git-mirror/retirement/{receipt.json,dependency-cleanup.json}` et `engine-detach/receipt.json` sous le même dossier d’état. Issue Raycast créée et vérifiée : dotfiles#168.
- Ancien miroir Jasmine : 333 fichiers suivis comparés, aucune différence ni absence ; seul fichier supplémentaire hors dépendances/caches : marqueur `.MIMIRELATION_MUTAGEN_MIRROR`. Le checkout expérimental Pi engine reste séparé.
- Validation ciblée : huit tests dédiés (miroir/migration et bascule historique), contrôles de source/profil distants, deux attaches réelles, 50 inventaires stricts, index/dépendances et matrice de reconstruction réussis. HTTPS accueil, People et identité en 200 ; PocketBase backup en succès.
- Suite globale exécutée, résultat non vert : contrat Mimosa `test-mimosa-surrealist-endpoint.sh` refusé car il attend la liste Tailscale sans `unix`, tandis que le script partagé modifié l’inclut. La garde de stabilité a aussi détecté des modifications du workspace pendant la suite, dont les dernières corrections documentaires de cette migration. Aucun succès global revendiqué. Rapport : `/var/folders/83/kwyrnwtx5jdfcgv0cfryqzg00000gn/T/infra-guardrail-run.DqQSbd/results.jsonl`.
- Postflight navigateur initialement en attente à cause du refus des arguments de l’outil natif. Le 31 octobre 2026, le propriétaire rapporte que l’application lui semble fonctionner dans son navigateur. Cette observation couvre le fonctionnement général affiché, sans prétendre à un test exhaustif ni à un scénario People précis. Identité HTTPS recontrôlée en 200, source/runtime/protections/sauvegarde revalidés ; `finish` a enregistré le journal en `complete`, sans redémarrage. Preuves locales : `~/.local/state/infra/mimirelation-dev/{owner-browser-proof.json,finish-owner-receipt.json}`. L’issue reste ouverte ; publication Git et retrait des anciennes copies restent distincts.

## Renommage du checkout — 1er novembre 2026

- Convention des checkouts `/srv/<projet>-dev/<projet>` et `<projet>.<variante>`, alignée sur Worktrunk côté Mac ; imposée par `ops/dev-shell/manage.py` et `tests/inventory/test-dev-checkout-layout.py`.
- Préflight lecture seule : 12 fichiers déployés identiques à infra avant modification, HEAD `25cc4a1e`, worktree propre.
- `layout/manage.py apply` (source `e1f24c62…`) : `/srv/mimirelation-dev/repo` renommé en `/srv/mimirelation-dev/mimirelation`, lien de compatibilité `repo → mimirelation`, service redémarré sur le nouveau `WorkingDirectory`, HEAD et état Git inchangés. Journal `/var/lib/mimirelation-dev-layout/journal.json` en phase `complete`.
- Sauvegarde sur le nouveau chemin restaurée et vérifiée : snapshot `b036491e`, 368 fichiers, fichier fictif non committé et exclusions vérifiés ; timer réactivé.
- Santés 5173/8170/8181 en 200, graphe Vite HTTPS via Tailscale : 65 ressources. `just dev-shell jasmine apply` : `FISH_PROFILE_OK`, `INFRA_DEV_REPO` sur le nouveau chemin.
- Pi d’avant le renommage (conversation vide, saisie parasite effacée) quitté par `/quit`, quatre shells inactifs fermés, nouvelle fenêtre TUIOS `pi` lancée via `launch.sh --continue` dans le nouveau checkout. `finish` : aucun processus bloquant, lien `repo` retiré, journal en phase `finished` (source `560b3d19…`, correctif de détection par ticks noyau sous LXCFS). Service et timer actifs, santé 200. L'aperçu 5174 était déjà arrêté manuellement (`^C`) avant l'opération ; non relancé.

## Liaison pi-engine et audit du picker — 1er novembre 2026

- [infra#859](https://host.tailnet.example/jeremiealcaraz/infra/issues/859) créée et vérifiée, p2/c3/ready. [Audit détaillé](WORKTREE-PICKER-AUDIT.md) : popup réelle Mac → SSH → Jasmine, Entrée et retour au panneau d’origine ; 13 lignes dont dix worktrees sur fixtures avec espaces, scan médian 0,0396 s, dix ouvertures sans doublon. Les tests de retrait refusent dirty, conservent la branche et montrent la perte des métadonnées privées sans archivage. Sessions temporaires nettoyées.
- Blocage reproduit sur le client TUIOS 0.11.1 : `switch-session --client ID` appelé depuis Jasmine est refusé par `hostCommandAllowed`, même en ciblant le client isolé exact. Le parcours intersessions exige une correction TUIOS ou une orchestration côté client à prouver ; le rendu visuel Kitty reste à vérifier. Pas de picker ni de binding permanent installé.
- Après autorisation explicite de la méthode directe, `experiment/link-worktree.py` a lié `/srv/mimirelation-dev/mimirelation.pi-engine` au principal sur sa branche existante `pi-engine-test` : 243 références importées sans conflit, 345 fichiers/permissions/liens identiques, index et diffs staged/unstaged identiques. Trois journaux de checkpoints conservent leurs enregistrements ; seule leur racine Mac obsolète est adaptée. L’ancien `.git` complet est archivé.
- Snapshots chiffrés `fdad36af` avant et `57d31fd6` après, tous deux restaurés isolément. Le second prouve la réparation des pointeurs dans la copie et l’usage du Git commun ; `git fsck --full` passe. Reçu Jasmine `pi-engine-worktree-conversion/receipt.json` sous l’état workspace, phase `complete`. Ne pas rejouer la migration.
- Service canonique resté actif avec PID 3454552 ; démo relancée et HTTP 200, timer actif. Contexte distant actualisé, contrôle `manage.py check` réussi et session Pi existante conservée. Trois tests de conversion passent sur Mac et Jasmine ; 14 tests ciblés locaux passent au total. Aucun inventaire modifié, aucune nouvelle exécution de la suite globale revendiquée.

## Solution expérimentale au refus intersessions — 1er novembre 2026

- [Patch et preuve](tuios-switch-experiment/README.md) sur la même base TUIOS 0.11.1 : autorisation limitée à `switch_session` avec un seul nom de session, et export de `TUIOS_CLIENT_ID` dans les command keys. Les requêtes visant un autre hôte et les commandes de configuration restent refusées par les tests ciblés.
- Binaire Mac séparé compilé, suites ciblées session/app réussies. Vraie instance Kitty 0.46.2 temporaire : popup sur Jasmine, dix transitions A/B vers des fenêtres existantes, bon focus, aucun doublon, annulation par Échap. Un second client officiel demeure dans A ; son propre appel de contrôle reproduit le refus initial. Le correctif n’exige aucune modification du TUIOS installé sur Jasmine.
- Reçu `~/.local/state/infra/tuios-worktree-picker-audit/switch-experiment/kitty-proof.json`, outcome `verified`, deux sessions temporaires nettoyées, session `mimirelation` conservée. Le client habituel n’a pas été remplacé ; le correctif doit être intégré et épinglé avant livraison du picker.

## Passage de Jasmine à TUIOS 0.12.1 — 1er novembre 2026

- Test isolé préalable (daemon `--server t0121`, XDG temporaires, dépôt fixture sous `/var/tmp`, supprimé ensuite) : détection automatique d’un worktree lié existant, `[worktree] path = "{{ repo_path }}.{{ branch | slug }}"` crée `proj.<branche>` à côté du principal, `worktree rm` refuse un worktree sale sans rien supprimer.
- ⚠️ `tuios hosts sync jasmine --binary …` a installé le binaire à l’emplacement de `command` (`/srv/mimirelation-dev/tuios-link.sh`) au lieu de `/root/.local/bin/tuios`. Script restauré atomiquement depuis `/opt/infra/mimirelation-dev/declaration/tuios-link.sh` (SHA-256 identique à Git, mode 0700). **Ne plus utiliser `hosts sync` pour Jasmine tant que `command` pointe vers le lien.**
- Binaire officiel Linux x86_64 0.12.1 (checksum de release vérifié) installé à la main sur `/root/.local/bin/tuios` : fichier temporaire du même dossier, empreinte, exécution, renommage. Retour arrière : `/var/tmp/tuios-0.11.1-rollback`.
- `/root/.config/tuios/config.toml` (non géré par infra) : ajout de la section `[worktree]` ci‑dessus, lue par `tuios config origin worktree.path`. Copie précédente `/var/tmp/tuios-config.toml.before-0.12.1`.
- `tuios restart-server --yes` avec Pi `idle` et shells inactifs : daemon 0.12.1, session `mimirelation` revenue avec le même ID et trois fenêtres, client Mac rattaché ; Pi arrêté (conversation sur disque).
- Session détachée `mimirelation.pi-engine` ouverte dans le worktree : `tuios worktree ls` liste les deux sessions sous le dépôt `mimirelation` (`main` et `pi-engine-test`, 19 changements comptés). `git status` inchangé (17 lignes).
- Client Mac `tuios-patched` 0.12.1 : preuve Kitty à deux clients rejouée contre ce daemon, `verified`, 10 transitions, nettoyage complet.

## Popups épinglées et ouverture des liens sur le Mac — 4 novembre 2026

- `ops/tuios-tools` : `worktrees`, `urls` et `tuios-open` à la révision `f4ff1ef` (Go 1.26.3). Deux constructions depuis un cache vide donnent les mêmes six empreintes. `install` puis `check` sur `marigold` et `jasmine` : tout `ok`, empreinte revérifiée sur Jasmine avant le renommage.
- `hosts/marigold/services/tuios-open` : LaunchAgent à la demande (`inetdCompatibility`), socket `srw-------` dans un dossier `0700`. `check` envoie un non-lien, le relais répond `err` sans rien ouvrir.
- Tunnel SSH `jasmine-tuios` (`RemoteForward`) ouvert à part, sans multiplexage : `/root/.cache/tuios-open.sock` présent en `0600`. `tuios-open https://example.com/?…` sort à 0, et l’onglet s’ouvre sur le Mac. Dans une session jetable `urlproof-*`, la popup `urls` affiche `Ouvert : https://example.com/?tuios-open-popup` après ⏎. La session a été supprimée et `mimirelation` n’a pas été touchée.
- Tunnel fermé : le socket disparaît. `tuios-open` répond alors « relais du Mac injoignable » (exit 1), et `urls` copie le lien à la place. `file:///etc/passwd` est refusé.
- Le client TUIOS du Mac n’a **pas** encore été basculé : le nouvel `addr` (`jasmine-tuios`) ne s’applique qu’après `tuios config apply`, lancé hors de TUIOS, ce qui rétablit le lien vers Jasmine.
- Aster : non installé. Tailscale 1.96.4 refuse le `RemoteForward` de socket ; la mise à jour est à approuver.

## Pin TUIOS unique et passage à 0.13.3 — 29 novembre 2026 (infra#924)

- `ops/tuios/release.json` devient la seule source de la version TUIOS : version, commit `135eb829`, empreintes de l'archive et du binaire Linux. `pilot.json` de Jasmine et d'Aster, `install-tools.sh` de Primrose et `terminal.py` n'ont plus de pin propre ; `test-host-capabilities.py` refuse toute réintroduction.
- `just tuios install <host>` : archive officielle téléchargée sur le Mac, archive puis binaire vérifiés contre le pin, envoi par `tailscale ssh`, fichier `.next` revérifié sur l'hôte, renommage atomique. Copie de retour arrière `/var/tmp/tuios-<empreinte>.rollback`. Aucun redémarrage de daemon. `hosts sync` n'est toujours pas utilisé.
- Ordre : Aster (aucune session), Primrose, puis Jasmine. Chaque `tuios restart-server --dry-run` a été lu avant `--yes`.
- Aster : 0.11.1 → 0.13.3, daemon redémarré sans session. `pi-dev-pilot check` vérifié après mise à jour de la copie distante de `pilot.json` (ancienne copie `/var/tmp/pi-dev-pilot.json.rollback`).
- Primrose : 0.12.1 → 0.13.3. Pi de `cal-worker-agent` inactif (CPU inchangé), arrêté par le redémarrage ; session `cal-worker` revenue avec le même ID. `workspace terminal-start primrose cal-worker` : `reused`, même ID.
- Jasmine : 0.12.1 → 0.13.3. Les deux Pi sans activité CPU, aucun client attaché. Sessions `mimirelation` et `mimirelation.pi-engine` revenues avec les mêmes ID et le même nombre de fenêtres ; Pi arrêtés (conversations sur disque). Copie distante de `pilot.json` remplacée (ancienne `/var/tmp/mimirelation-dev-pilot.json.rollback`) ; `manage.py check` vérifié.
- Client Mac `tuios-patched` 0.13.3 : preuve Kitty rejouée contre le daemon 0.13.3, `verified`, 10 transitions, Escape annule, aucune vue dupliquée, contrôle négatif Homebrew 0.11.1 refusé, sessions du propriétaire préservées, nettoyage complet. Un premier essai interrompu par un délai de l'outil a été nettoyé à la main (Kitty, daemon isolé, deux sessions `*859-*`).
- Retour arrière par hôte : remettre la copie `/var/tmp/tuios-<empreinte>.rollback` à la place du binaire, puis `tuios restart-server`.

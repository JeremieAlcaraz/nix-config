# État de l’intégration Google et Beeper — 17 novembre 2026

Suivi : https://host.tailnet.example/jeremiealcaraz/infra/issues/899

## État observé sur Hyacinth

| Élément | Preuve | État |
| --- | --- | --- |
| gogcli | Commit `32de059716de3be12a6ce4fa711643fc42fcf6ed`, binaire Linux contrôlé par SHA256 | Installé, pro authentifié et jeton valide |
| beeper-cli | Archive officielle 0.6.4, SHA256 vérifié | Installé |
| Beeper Server | Stable 4.3.308, installé par le CLI, archive contrôlée par SHA512 | Actif, compte connecté, appareil vérifié et état `ready` |
| API locale | HTTP 200 sur `/v1/info`, socket exclusivement `127.0.0.1:23373` | Vérifié |
| Environnement Hermes | UID 0, `gog`, `gog-pro` et `beeper` dans le PATH réel | Vérifié |
| Gateway | Actif, PID `13908` conservé pendant le déploiement | Aucun redémarrage effectué |
| Deuxième application | `unchanged`, `changed: 0` sur chacun des trois plans observés | Vérifié |
| Profils privés | Dossiers Google et Beeper en `0700` | Vérifié |
| Sauvegarde Beeper | Snapshot chiffré, restauration isolée de 26 fichiers, deux bases SQLite intègres | Vérifié après connexion et validation appareil |
| Planification | `beeper-server-backup.timer` actif | Quotidien 03:35 + jitter |
| Skills Hermes | `google-pro` et `beeper` (séparés le 2026-11-17), découverts par `tools.skills_tool.skills_list()` | Installé |

La restauration isolée n’a lancé ni serveur restauré ni connexion à Beeper cloud.
La preuve finale couvre les sessions connectées et les clés reçues après
vérification de l’appareil. Après le redémarrage du seul serveur Beeper pour le
backup, `ready`, `verified: true` et `firstSyncDone: true` sont conservés ; le
gateway Hermes reste actif avec le PID `13908`.

## Validation du code

`just capabilities-test` passe : 154 tests couvrant les nouveaux outils et les
régressions capacités/workspaces/convergence. Le validateur structurel du skill
et `git diff --check` passent. L’inventaire strict et les vues générées sont
valides après ajout des workloads. La suite complète `inventory-guardrails`
a terminé 128 étapes : 126 passent, deux dépassent le délai de 600 secondes :
`test-validator.py` et `test-daisy-simple-host-promotion.sh`. Elle n’est donc pas
entièrement verte. Les cinq étapes Hyacinth passent, dont restauration,
synchronisation, rehearsal et adaptateur de certification.

Les tests ciblés couvrent notamment plan périmé, corruption, refus de remplacement,
interruption non rejouée, deuxième application, préservation du profil,
identité Google fictive et récupération des données SQLite présentes dans le WAL.
Ils ont aussi été exécutés avec le Python 3.9 utilisé par `just` sur Marigold.
Aucun LXC de recette supplémentaire n’a été créé.

## Correction de découverte Google dans Hermes

Le premier montage exposait seulement `gog-pro`. Hermes cherchait `gog` et le
jeton de son ancien script Google Workspace, puis concluait à tort à une absence
d’accès Google malgré le profil pro valide. La convergence gère maintenant
`/usr/local/bin/gog` comme lien vers le même wrapper pro. La création du seul
alias a été appliquée avec un plan observé ; une nouvelle application retourne
`unchanged`. Le binaire et les credentials n’ont pas été réinstallés.

Avec les variables d’environnement et le répertoire de travail du gateway
PID `13908`, `command -v gog` et `command -v gog-pro` réussissent,
`gog auth list --check --json` confirme le compte pro exact et `valid: true`,
et une lecture Drive bornée réussit. Le skill livré via le lien runtime
précise ce diagnostic et les différences avec l’ancien connecteur, `gcloud`
et `gws`. Aucun redémarrage du gateway. Quatre nouveaux tests vérifient
l’alias standard, sa création isolée et les refus de collisions.

## Authentification validée

Google : après déverrouillage de 1Password, les trois objets pro existants ont
été importés dans la session tmux `op-work`. `auth list --check` confirme le
compte pro exact et `valid: true` ; une lecture Drive bornée réussit. Le contrôle
d’import accepte désormais les métadonnées de récupération sans secret client,
tout en vérifiant le client ID et tout secret présent. Les 13 tests ciblés
d’import/sauvegarde passent, dont trois nouveaux cas de cohérence du client.

Beeper : l’adresse `you@example.com` a été fournie par Jérémie. Le code
a été récupéré uniquement dans le mail de connexion ciblé du compte Google pro,
sans exposer son contenu. Le compte existant est connecté, `authenticated: true`,
et la lecture de l’API comptes réussit (neuf connexions). Jérémie a confirmé que
les éléments de vérification correspondent ; la confirmation SAS côté Hyacinth
a été appliquée. Le serveur est `ready`, `verified: true`, `firstSyncDone: true` ;
les clés de chiffrement ont été reçues. Une lecture `chats list --limit 1
--read-only` réussit sans exposer son contenu. Le défaut de SDK du CLI et le
parcours REST officiel utilisé sont documentés dans le README Beeper. Aucun
compte créé, aucune clé réinitialisée, aucun message de conversation envoyé.

Les déclarations `tool_connections` restent `pending` pour les permissions et
l’intégration métier formelle : ces lignes ne certifient pas l’authentification.
Les observations techniques ci-dessus établissent séparément l’accès pro et le
serveur vérifié. `business_actions: not-requested` reste inchangé. L’issue est techniquement prête pour revue ; sa clôture exige une acceptation
explicite distincte. La transition Gitea de reprise a été interrompue pendant
l’écriture : la relecture native constate `status:in-progress`, quatre commentaires
et aucun marqueur du commentaire `hyacinth-tools-899-verified-resume`. Le reçu
local est vide. Ce suivi est donc partiel et n’a pas été rejoué ou réparé
automatiquement ; la transition en revue n’a pas été exécutée. Les brouillons
locaux de reprise et de revue sont conservés pour une réconciliation autorisée.

Le code d’infrastructure est dans ce dépôt ; le skill est dans le dépôt `agents`,
sous `harness/hermes/skills/google-pro/` et `harness/hermes/skills/beeper/`. Les workspaces existants
et leurs changements indépendants ont été conservés.

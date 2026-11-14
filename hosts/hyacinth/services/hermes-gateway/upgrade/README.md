# Hermes 0.17.0 → 0.21.5 — upgrade accepté (#842)

Issue : https://host.tailnet.example/jeremiealcaraz/infra/issues/842

## Acceptation utilisateur et clôture — 5 octobre 2026

Après échanges réels, l'utilisateur valide explicitement « tout est au vert »
et demande la clôture de #842. Plannotator s'affiche en moins de dix secondes
sans nouveau cycle d'onboarding lors du dernier essai rapporté. Il s'agit d'une
acceptation opérateur/utilisateur, pas d'une nouvelle suite E2E automatisée.

Le journal technique demeure `activated_pending_e2e` : aucune réécriture du
journal de cutover pour fabriquer une preuve de test. Aucun autre redémarrage,
suppression de copies rollback ou changement de secret n'est effectué pour la
clôture. La couverture des deux nouvelles bases reste un point de suivi explicite
ci-dessous ; la validation utilisateur n'est pas une certification de backup.

## Cutover exécuté après accord « OUI » — 5 octobre 2026

**Hermes 0.21.5 / `83eef741` est actif**, PID **118740**, depuis 11:57:43 UTC.
Le contrôleur retourne `activated_pending_e2e`, sans compensation nécessaire.
Snapshot final après arrêt planifié :
`63273f5deed235ea2e2bc6b2f13ada97ee3c70d040d1cc6c71ddc8be484de2e2`,
daté 11:56:51 UTC. L'historique réel au cutover (plus récent que la copie de test)
contient **257 sessions / 3 507 messages** ; toutes les lignes historiques sont
conservées. Ancien source/venv et runtime complet gardés aux chemins `.previous-842`.

Contrôles post-activation : versions source/package 0.21.5, PID runtime/système
identique, zéro agent actif, policy manual/cron deny, YOLO false, délégation 3/50,
auto-prune false, checkout skills inchangé, absence unité utilisateur. Telegram,
email et API server connectés par le nouveau PID : mêmes plateformes qu'avant,
aucun nouveau connecteur. Six bases présentes et intègres. Clover `GET /v1/models`
retourne 200 avec le modèle configuré listé ; aucune inférence/test payant envoyé.

Au checkpoint technique initial, les échanges réels Telegram/Clover/Plannotator
restaient à valider. L'acceptation utilisateur ultérieure est consignée ci-dessus.
Ne pas confondre les sondes techniques de connectivité avec cette acceptation.
Surveiller aussi la couverture backup des nouvelles bases `runs_idempotency.db`
et `shared-state.db` : la procédure historique en listait quatre. Ne pas supprimer
les sauvegardes/copies de retour arrière pendant cette observation.

## Préparation du cutover final — 5 octobre 2026

Le candidat est publié et installé dans un release séparé, **pas activé**.
Voir [le déroulé exact et son retour arrière](CUTOVER-842.md).

Inspection réelle du contrôleur préparé : PID 106265 actif, ancien package 0.17.0,
candidat 0.21.5, zéro agent actif, auto-prune false, aucune unité utilisateur ni
journal d'une précédente tentative. Tests de compensation offline **4 PASS**, plus
**3 tests de répétition et 7 tests de sync PASS** ; échange atomique/inverse Linux
sur sandbox réussi. Ces preuves sont distinctes d'un rollback de production.

Le contrôleur exige un accord sur le SHA/PID, prend un snapshot final après drain,
garde l'ancien source/venv et le runtime complet à leurs inodes originaux, puis
compense si le démarrage candidat échoue. Aucun `hyacinth-apply`/sync en place.
La fenêtre doit être confirmée avec avertissement d'interruption Telegram. Les E2E
réels Telegram/Clover/Plannotator restent à valider après activation ; le résultat
initial sera `activated_pending_e2e`, pas une certification finale.

## Diagnostic de l'historique — 5 octobre 2026, 10:49–10:59 UTC

Cause isolée : la fixture utilisait une configuration minimale sans la règle
`sessions.auto_prune: false` **déjà présente dans la configuration live**.
Le candidat adopte sinon `auto_prune: true` et `retention_days: 90`, puis lance la
maintenance au démarrage. Cette fixture supprimait 175 sessions et 1 785 messages
sur la copie du snapshot. Aucune suppression de production.

Avec `auto_prune: false` et `auto_archive: false` dans la fixture : **253 sessions,
3 462 messages, zéro ajout/suppression, zéro modification de message** après deux
cycles de démarrage/arrêt planifié (exit 0). Les quatre bases restent intègres.
La colonne brute `system_prompt` change par déduplication de schéma v25 ; jointure
vers `system_prompts` vérifiée : **zéro prompt historique changé ou manquant**.

Diagnostic via le release/venv déjà préparé, sans reconstruction ni suite générale.
Rapports uniquement agrégés, aucun contenu utilisateur affiché. PID de production
106265 inchangé ; copies temporaires supprimées. Le blocage historique est levé :
préserver impérativement la politique live, ne jamais copier une configuration
minimale/de développement lors du basculement. Cela ne certifie pas encore une
activation réelle ni les E2E Telegram/Clover/Plannotator réels.

## Diagnostic du code de sortie — 5 octobre 2026

**Le code 1 observé est expliqué par la politique d'arrêt d'Hermes, pas par une
panne établie.** La fixture faisait `systemctl stop` sans écrire le marqueur
`planned-stop`. Le handler traite alors SIGTERM comme un signal inattendu,
positionne `signal_initiated_shutdown`, et `_resolve_gateway_exit_verdict`
retourne intentionnellement False ; le CLI traduit ce résultat en exit 1 pour
permettre la relance par le superviseur.

Le vrai chemin opérateur `systemd_stop` dans `hermes_cli/gateway.py` appelle
`_mark_planned_stop()` **avant** `systemctl stop`. Le verdict d'un arrêt planifié
est True (exit 0) en l'absence d'une autre erreur. Ces deux décisions ont été
vérifiées hors ligne avec les fonctions exactes du candidat, sans importer le
runtime ni lancer un gateway. Références :
`gateway/run.py:_start_gateway_make_shutdown_signal_handler`,
`gateway/run_shutdown.py:_resolve_gateway_exit_verdict`,
`hermes_cli/gateway.py:systemd_stop`.

Le critère de la fixture « raw systemctl stop doit retourner 0 » était donc
incorrect. Il faut tester le protocole d'arrêt planifié, uniquement pour le PID
et HOME de la fixture, sans invoquer le CLI opérateur qui pourrait cibler le
service de production. La répétition Linux corrigée n'a pas encore été exécutée :
le rollback complet demeure non certifié, mais **exit 1 brut n'est plus une
raison suffisante de conclure à un défaut du candidat**.

## Essai ciblé du 5 octobre 2026 — arrêt non certifié

Un seul essai Linux, plafonné à 180 secondes, arrêté en échec après **56,295 s**
(170,6 MiB maximum). Les quatre constructeurs de stores et la relecture avec
l'ancien code/venv passent : 253 sessions, 3 462 messages, digests inchangés,
schéma 16 → 30 sur copie et schéma 16 conservé dans le snapshot original.

Fixture corrigée : préservation du véritable `INVOCATION_ID` fourni par systemd,
sans `--force` ni faux marqueur ; rafraîchissement automatique des unités installé
neutralisé uniquement dans la fixture ; attente de `/health` **et** de
`gateway_state=running`. Enregistrement du vrai code de sortie, sans le modifier.

Malgré ces contrôles, le premier arrêt candidat par SIGTERM retourne **1**.
Le journal confirme `under_systemd=yes`, parent systemd. Le processus atteint
`running`, mais cela ne suffit pas à prouver la fin de toutes les phases internes
de démarrage. Cause exacte du code 1 non établie ; ne pas conclure à un défaut
production ni à un shutdown propre. Le deuxième cycle, le gateway legacy et les
tests situés ensuite ne sont pas exécutés. Aucun autre essai ni activation lancé.
**NO-GO maintenu** ; prochaines investigations limitées au chemin de shutdown.

## Récupération 1Password — vérifiée le 4 octobre 2026

Après accord explicite pour l'accès via l'application, récupération ciblée de la
note **`sops-age-key`**, coffre **`Personal`**, compte **`my.1password.eu`**,
champ **`notesPlain`**, référence déjà documentée dans `docs/guides/secrets-sops.md`.
Aucun nouvel item ou « dossier » n'a été créé.

La clé récupérée correspond au recipient configuré ; un HOME vierge refuse
l'accès ambiant puis déchiffre avec cette clé les deux fichiers chiffrés :
`secrets/common.yaml` et
`hosts/hyacinth/services/hermes-gateway/secrets/hermes-gateway.yaml`.
Valeurs jamais affichées, clé et copies temporaires supprimées. Cela prouve la
récupération des secrets versionnés, pas une nouvelle connexion Google Drive ni
un rollback du gateway. Le point d'accès indépendant 1Password est levé.

## Dernier contrôle borné — 4 octobre, 18:06–18:21 UTC

- Constructeurs des **quatre stores** exécutés sous Linux sur copies du snapshot,
  puis ancien code/ancien venv sur copies originales : intégrité et digests des
  colonnes historiques conservés (hors métadonnée de version du schéma).
- Fixture API du candidat : deux réponses `/health` HTTP 200 sur deux démarrages,
  PID de production inchangé. Le journal indique toutefois un exit 1 après arrêt :
  ne pas certifier un shutdown propre à partir du seul succès de `systemctl stop`.
- Fixture legacy : refus du garde « gateway déjà supervisé ». Aucun `--force`,
  aucun arrêt de production pour contourner ce garde. Rollback lifecycle **non certifié**.
- SQLite liée 3.46.1 : le candidat détecte le risque WAL-reset et utilise DELETE.
  Ce comportement doit être conservé ou le runtime SQLite corrigé avant activation.
- 1Password : pas de service account disponible ni référence exacte connue du
  dossier de récupération ; demander l'accord avant l'accès via l'application.
- Aucun E2E réel Telegram/inférence Clover envoyé. Aucun nouveau test général.

Les preuves antérieures ci-dessous restent datées de leur exécution ; ces nouveaux
résultats ne constituent pas un go production.

## État au 4 octobre 2026

**Préparation et répétition réalisées ; aucun basculement de production.**
CT113 sur `crocus` reste en 0.17.0, Python 3.13.5, avec le même gateway
(PID 106265, démarré le 22 septembre). Aucun second polling Telegram,
installation Desktop, accès au navigateur personnel, nouveau connecteur,
changement Tailscale ou remplacement de CT.

| Élément | Référence vérifiée |
| --- | --- |
| Upstream stable | `v2026.9.24`, version `0.21.5` |
| SHA upstream | `f97608f178d1ffeca59860195ab7da295f7c8e5f` |
| Fork de départ | `e88fb17f83341edf0cdec62d6d0419cf8eaea64f` |
| Candidat intégrant le fork | `83eef741bd07d5d39d5d5ecb4b9bba022c9544fb` |
| Snapshot natif répété | `078448ae5e3a83b479aaa6ad86ba1ff573538b363b8f19c94669cad2be44f0ba` |
| Date snapshot | `2026-10-04T03:13:16.179926185Z` |
| Repository Restic | `rclone:gdrive_crocus:hyacinth-hermes-runtime` |
| Runtime live | `/root/.local/state/hermes-runtime` |
| Skills live | `/root/c/agents/harness/hermes/skills` |

Le candidat est un commit de merge à deux parents (upstream stable et ancien
fork), préparé dans une copie **détachée** :
`~/.local/state/infra/hermes-upgrade-842/source`. Il est intégré **localement**
par fast-forward dans `~/code/hermes-agent` sur la branche existante
`infra-384-plannotator-callback`, sans switch/création de branche ni réécriture
d'historique. L'ancien HEAD reste parent du merge. Le CLI local est réparé
avec un venv verrouillé à son chemin attendu ; `hermes --version` isolé
confirme 0.21.5. Configuration/auth du harness local non modifiées.

La publication du candidat reste un gate après les validations requises par
le dépôt Hermes ; ne pas confondre ce SHA local avec un artefact déjà publié
sur Gitea. L'accès SSH GitHub était indisponible (agent de clés) : lecture du
tag public par HTTPS, sans modifier les remotes ni leur authentification.

## Compatibilité du fork

Les neuf commits Plannotator/revue des skills ne s'appliquaient plus directement :
plusieurs points d'entrée upstream ont été scindés. Le portage conserve :

- routes HTTP réelles via le mixin `api_server_plannotator` et la table de routes ;
- consentement utilisateur, états par profil et callbacks signés/expirables ;
- livraison via le résolveur d'adapter du profil autorisé, sans emprunter le bot
  du profil par défaut quand l'adapter local manque ;
- routage du message inbound vers le skill Plannotator ;
- outil `skill_patch_review`, publication des mutations réussies sur une branche
  de revue du checkout **réel** des skills, sans changer le checkout courant ;
- usage mémoire/revue en arrière-plan existant.

Les tests HTTP à date fixe expirée ont été corrigés pour utiliser la même
horloge que le handler. Clover garde son endpoint, sa clé dédiée et son transport
`codex_responses` sur les chemins principal et auxiliaire. Les tests utilisent
**des clés fictives**, pas les credentials ni une inférence facturée.

## Preuves et limites

- Restauration native temporaire : **68.494 MiB**, **282 fichiers** validés ;
  intégrité des quatre bases (`state.db`, `kanban.db`,
  `verification_evidence.db`, `response_store.db`).
- Répétition sur copies des données, d'abord macOS puis **Linux sur CT113** :
  `state.db` passe du schéma **16 à 30** ; **253 sessions et 3 462 messages**
  conservés, identifiants et digest du contenu historique identiques.
- Rollback de données répété sous Linux : l'ancien code **et son ancien venv**
  relisent une copie du snapshot initial, au schéma 16. On ne tente jamais de
  donner une base migrée à l'ancien code.
- Candidat installé depuis `uv.lock` avec uv **0.12.23**, extras
  `dev,messaging,anthropic` pour la répétition ; uv 0.9.7 ne lit pas ce projet.
  Pas d'upgrade global d'uv, ni installation apt après le manque d'ensurepip.
- **156 tests / 18 fichiers passent sous Linux**, plus les guardrails offline
  du sync et de la répétition. Imports de l'entrée gateway réussis en 0.21.5.
- Job Linux borné à **512 MiB / 50 % CPU / 600 s**, pic observé **196.8 MiB**.
  Répertoires, venvs, copies de credentials restaurées et unité temporaire nettoyés.
- Guardrails infra : **110 contrôles individuels PASS** avec
  `just --shell bash --shell-arg=-c inventory-guardrails` (Python 3.13 de marigold).
  La première passe complète a réussi. La passe après ajout du verrou de version
  conserve 110 PASS, mais le garde final refuse l'état Git partagé/verrouillé.
  Son origine n'est pas établie. Une relance en copie a atteint le watchdog de
  480 s ; son `core.worktree` pointait encore vers le workspace original, donc
  cette copie n'était pas correctement isolée. Ce réglage a été corrigé, sans
  nouvelle relance générale. Ne pas présenter cette relance comme une suite
  complète certifiée. Les **7 tests de sync** et **3 tests de répétition** passent.
  Le shell login par défaut sélectionne Python système 3.9 et expose un échec
  préexistant du test de budget inter-processus sur macOS ; aucun budget n'a été
  relevé et aucun test ignoré. Le helper de répétition est aussi testé en 3.9.
- Aucun gateway lancé par les tests, cron jamais démarré, credentials du runtime
  non chargés par les processus candidat ; historique initial inchangé.

**Ce n'est pas une certification de déploiement complet** : pas de lifecycle
start/stop/rollback systemd répété, pas d'E2E Telegram/Plannotator/Clover réel,
pas de toute la suite upstream, pas de migration constructeur des trois autres
stores ni de profils supplémentaires. Ces limites ne doivent pas être transformées
en cases « pass » à partir des seuls tests ciblés. Les logs privés et rapports
restent sous `~/.local/state/infra/hermes-upgrade-842/`, jamais dans Git.

## Commandes de préparation (depuis marigold / infra)

```bash
# Inspection sans stop, restart ou sortie de secrets
bash hosts/hyacinth/scripts/upgrade-preflight.sh --inspect

# Répétition Linux temporaire, pas un déploiement
bash hosts/hyacinth/scripts/rehearse-upgrade-linux.sh --run \
  83eef741bd07d5d39d5d5ecb4b9bba022c9544fb \
  078448ae5e3a83b479aaa6ad86ba1ff573538b363b8f19c94669cad2be44f0ba

# Optionnel : export privé de quatre DB seulement pour répéter sur macOS
bash hosts/hyacinth/scripts/stage-upgrade-databases.sh --snapshot \
  078448ae5e3a83b479aaa6ad86ba1ff573538b363b8f19c94669cad2be44f0ba

# Contrôles offline enregistrés dans les guardrails Hyacinth
python3 tests/inventory/test-hyacinth-sync-runtime.py
python3 tests/inventory/test-hyacinth-upgrade-rehearsal.py
```

L'export local doit rester en permissions privées (répertoire 0700, fichiers 0600).
Les DB contiennent l'historique privé, même si `.env`/`auth.json` ne sont pas exportés.
Ne pas les joindre à l'issue. Une restauration complète expose des secrets dans
son dossier temporaire ; le job Linux le supprime **avant** tout test candidat.

## Ownership et pièges corrigés

Le filtre de sync protège désormais **toutes** les DB/sidecars, cron, pairing,
platforms et états de revue/Plannotator ; source `.venv`, `venv` et `.env*` sont
exclus. `--source-only` saute complètement le runtime/config/auth et ne copie
pas le checkout des skills. Le sync refuse désormais un changement de version
avant tout staging/envoi ; métadonnées illisibles ou gateway actif sans source
échouent fermées. Aucun flag de contournement. Le refus live **0.17.0 → 0.21.5**
a été vérifié sans écriture de runtime. Le skill opérateur et son script de
statut sont corrigés dans le dépôt `agents` (chemin live, backup natif, branche
préservée et lecture de métadonnées sans démarrer le CLI ni son update checker).

Mais le sync source extrait toujours **en place** : fichiers upstream supprimés
possiblement résiduels, dépendances anciennes, imports d'un processus actif
potentiellement mixtes. Un sync complet copie encore `config.yaml`, `.env` et
`auth.json` locaux. **Ni `--source-only`, ni `just hyacinth-apply` ne constituent
un basculement sûr pour ce saut de version.** Ne pas les utiliser comme raccourci.

## Gates avant activation — feu vert séparé obligatoire

1. Publier le candidat déjà intégré localement, après la suite demandée par le
   dépôt Hermes, en préservant l'historique et la branche existante. Le CLI local
   est réparé, mais cela n'est **pas** une migration du CT. Pour reproduire son
   installation : uv 0.12.23, `sync --frozen --python 3.13` et extras
   `dev,messaging,anthropic,mcp`, `UV_PROJECT_ENVIRONMENT=~/code/hermes-agent/venv`.
2. Fermer les gaps ci-dessus, confirmer la configuration effective sans exposer
   de valeurs sensibles et certifier la procédure de lifecycle/rollback. Conserver
   `approvals.mode=manual`, `cron_mode=deny`, pas de YOLO, limites de délégation
   observées `3` enfants / `50` itérations ; ne pas activer de feature payante,
   télémétrie exportée ou connecteur par défaut.
3. Vérifier le dossier de récupération **1Password** (références de secrets,
   accès au repository Restic, ancien/candidat SHA et procédure). La réussite
   Restic ne prouve pas à elle seule que ce dossier est complet.
4. Obtenir l'approbation exacte du candidat et de la fenêtre. **Prévenir que les
   tâches Telegram/agents en cours seront interrompues**, puis drainer/arrêter
   explicitement le gateway ; aucune interruption pendant la préparation.
5. Prendre/valider le snapshot final après drain, préserver les états en échec,
   l'ancien code **et son venv avec ses chemins originaux**. Préparer la nouvelle
   source dans un répertoire vide de release et son venv à son chemin définitif
   (ne pas déplacer un venv après construction). Garder le même `HERMES_HOME`,
   les auth/config live et le checkout des skills ; pas de full sync local.
6. Implémenter/revoir le swap source atomique et son inverse avant de l'exécuter.
   Démarrer un seul gateway systemd ; contrôler service utilisateur absent,
   version, DB, autorisations, secrets redacted, Clover et callback Plannotator.
7. Observation et rollback si nécessaire : stopper le candidat, préserver son
   état pour investigation, remettre ancien code/dépendances **et snapshot
   pré-migration complet**, puis vérifier l'ancien gateway. Documenter les
   messages/tâches post-snapshot qui nécessiteraient réconciliation ; un ancien
   binaire seul n'est pas un rollback de données.

Référence backup/restauration live : [README natif](../backup/README.md).
Références upstream : [release pin](https://github.com/NousResearch/hermes-agent/releases/tag/v2026.9.24),
[docs de sécurité au tag](https://github.com/NousResearch/hermes-agent/blob/v2026.9.24/website/docs/user-guide/security.md).

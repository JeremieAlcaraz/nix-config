# hermes-config sur Hyacinth (infra#902, #903, #904, #917)

La personnalité (`SOUL.md`), les skills, `config.yaml`, les plugins, les hooks, les scripts et les définitions des tâches planifiées de Hermes vivent dans le dépôt privé `jeremiealcaraz/hermes-config`. Sa seule copie de travail est **`HERMES_HOME` lui-même**, `/root/.hermes` sur Hyacinth, l'emplacement par défaut de Hermes.

- Le `.gitignore` du dépôt est une liste blanche : tout est ignoré sauf `.gitignore`, `README.md`, `SOUL.md`, les skills listés dans `skills/.versioned-skills`, `config.yaml`, `plugins/`, `hooks/`, `scripts/` et `cron-definitions.json` (#917). `.env`, `auth.json`, `cron/jobs.json`, la mémoire, les sessions, les bases, les caches (`__pycache__`, `node_modules`), journaux et fichiers de clés ne peuvent pas entrer dans Git ; ils sont dans Restic.
- Frontière (documentation Hermes `profile-distributions.md`) : ce qui décrit Hermes va dans Git, ce qui est privé ou change à chaque échange reste dans Restic et 1Password. `config.yaml` ne contient que des noms de variables (`*_env`), jamais de valeur ; `hermes-settings.yaml` d'infra reste la référence des réglages déclarés.
- Pas de lien ni de lanceur : `/root/.local/bin/hermes` → `/root/c/hermes-agent/venv/bin/hermes`, qui utilise `~/.hermes` par défaut, comme le gateway.
- Mise en place de la clé de déploiement et du dépôt : `just hyacinth-hermes-config-checkout`. Sur un `HERMES_HOME` restauré depuis Restic, le script rattache Git sur place et ne récupère que les fichiers suivis manquants, sans rien écraser.
- Synchronisation : `just hyacinth-hermes-config-sync` installe `hermes-config-sync.timer` (toutes les 15 min).
  - Hermes modifie ses fichiers directement. La tâche enregistre `skills/`, `plugins/`, `hooks/`, `scripts/`, `config.yaml` et `cron-definitions.json` et les publie sur `main`, sans branche de revue ni PR. Tout fichier indexé hors de ces chemins fait refuser le commit.
  - Elle récupère ensuite les changements poussés ailleurs, en avance rapide uniquement.
  - Jamais de rebase, merge, reset ni push forcé : copie divergente, branche autre que `main` ou modifications hors de ces chemins bloquant l'avance rapide → l'unité échoue (`systemctl status hermes-config-sync.service`) et rien n'est écrasé.
- **Skills créés sur Hyacinth versionnés automatiquement (infra#904).** À chaque passage, `hermes-config-skills.py` repère les skills locaux : tout dossier `skills/**/SKILL.md` dont le `name` n'est ni dans `skills/.bundled_manifest` (fournis avec Hermes) ni dans `skills/.hub/lock.json` (installés depuis le hub).
  - Il les ajoute au bloc généré `BEGIN local skills … END local skills` du `.gitignore` et au bloc `BEGIN skills locaux` de `skills/.versioned-skills`, puis la synchronisation les commite avec le skill dans le même commit.
  - Les règles écrites à la main hors de ces blocs ne sont jamais modifiées et restent prioritaires (par exemple `github/github-repo-management` limité à son `SKILL.md`).
  - Un skill local supprimé disparaît du dépôt au passage suivant ; l'historique Git le conserve.
  - Garde-fous : chemin limité à `[A-Za-z0-9._-]`, skill de plus de 2 Mo signalé et ignoré, `.gitignore` modifié à la main sans commit → rien n'est ajouté et un avertissement est journalisé.
- **Garde anti-secret (#917).** Avant chaque commit, `hermes-config-state.py guard` relit les fichiers indexés et refuse tout le commit (unité en échec, rien de poussé, index vidé) si un fichier porte un nom de fichier d'identifiants (`.env`, `auth.json`, `*.pem`, `*.key`, clés SSH), contient une clé privée, un format de jeton connu (`sk-…`, GitHub, Slack, Google, AWS, Telegram), une valeur secrète de `.env` ou `auth.json`, un dépôt Git imbriqué, ou dépasse 1 Mio. Le journal donne le fichier et la règle, jamais la valeur. Corriger le fichier sur Hyacinth : le passage suivant reprend.
- **Tâches planifiées (#917).** `cron/jobs.json` mélange définitions et état d'exécution ; il reste hors Git. `hermes-config-state.py prepare` en écrit à chaque passage une copie triée des seules définitions (`cron-definitions.json` : nom, consigne, horaire, destination, `repeat_times`…), sans dates de dernier/prochain passage, compteurs ni erreurs : une exécution ne crée aucun commit, une modification d'horaire ou de consigne en crée un. Hermes ne lit jamais ce fichier ; la restauration des tâches vient de Restic (`cron/`), et l'historique Git sert à retrouver une ancienne définition.
- **Plugins et hooks (#917).** `plugins/<nom>/` (`plugin.yaml` + `__init__.py`) et `hooks/<nom>/` (`HOOK.yaml` + `handler.py`) sont versionnés. Un plugin installé par `hermes plugins install` garde son propre `.git` : la synchronisation l'écarte du dépôt parent par un bloc généré de `.git/info/exclude` (sinon Git n'enregistrerait qu'un pointeur) ; sa source et sa révision restent notées par Hermes dans `plugins/.install-metadata.json`, qui est versionné, et ses fichiers sont dans Restic. Un plugin ou hook n'est chargé qu'au redémarrage du gateway (`/restart` dans Telegram, qui attend la fin des tâches) ; un plugin doit en plus être listé dans `plugins.enabled`, déclaré dans `hermes-settings.yaml` (`just hyacinth-hermes-settings`).
- Les skills fournis par Hermes ou le hub restent ignorés par Git, même modifiés localement ; ils sont dans `/root/.hermes/skills` à côté des skills versionnés.
- L'outil historique `skill_patch_review` (branches `hermes/skill-patches/*`) est inerte : ses préfixes visent l'ancien chemin `harness/hermes-runtime/skills/`. À retirer de la fork `hermes-agent` lors de la prochaine mise à jour.
- Tests : `bash tests/inventory/test-hermes-config-sync.sh` (nécessite `flock`, donc à lancer sur Linux, par exemple dans un dossier temporaire de Hyacinth) ; sauvegarde des plugins/hooks : `python3 tests/inventory/test-hyacinth-backup-source.py` (dans `just inventory-guardrails`).

## Secrets du `.env` (infra#902)

- Source de vérité : 1Password. `hosts/hyacinth/services/hermes-gateway/hermes-env-secrets.json` relie chaque variable à sa référence `op://` (aucune valeur dans Git).
- `just hyacinth-env-secrets` (aperçu) puis `just hyacinth-env-secrets apply`, depuis la session tmux 1Password authentifiée sur Marigold.
  - Les valeurs passent uniquement par la mémoire et l'entrée standard SSH ; seules des empreintes tronquées sont affichées.
  - Seules les clés déclarées sont modifiées ; copie de sauvegarde `0600` avant écriture ; jamais de redémarrage automatique.
- Le `.env` sur Hyacinth reste la copie d'exécution et est sauvegardé chiffré par Restic.
- Notion : 1Password est la seule source (copie SOPS retirée). Vérification lecture seule : `just hyacinth-notion-check`.
- Mot de passe Restic de la sauvegarde Hermes : 1Password `hermes-runtime-restic-password` est la seule source ; le fichier SOPS `hermes-gateway/secrets/` est supprimé.

## Bascule vers `/root/.hermes` (infra#903, une seule fois)

Avant #903, l'état vivait dans `/root/.local/state/hermes-runtime` et les skills dans `/root/c/hermes-config`. La bascule ne fait que des renommages sur le même disque, sans rien copier ni supprimer ; tout ce qui est retiré va dans `/root/archives/hermes-home-903-<horodatage>/`.

1. `just hyacinth-hermes-home-cutover` : constat en lecture seule (dépose aussi les fichiers à installer dans `/root/.cache/hermes-903-stage`).
2. `just hyacinth-hermes-home-cutover prepare 903` : arrête le timer de synchronisation, puis pousser le nouveau `main` de `hermes-config`.
3. `just hyacinth-hermes-home-cutover apply 903` (accord explicite, ~1 min sans Telegram) : sauvegarde Restic vérifiée, arrêt du gateway, archivage de l'ancien `/root/.hermes` du 26 mai et des restes (lanceur, vocabulaire STT, `gateway-seed`…), rattachement Git, déplacement, installation des unités, redémarrage, synchronisation et contrôles. Lien temporaire de l'ancien chemin vers `/root/.hermes`.
4. En cas de problème : `just hyacinth-hermes-home-cutover rollback 903` défait les étapes faites, dans l'ordre inverse ; le timer reste arrêté.
5. Après 1–2 jours sans souci : `just hyacinth-hermes-home-cutover finalize 903` retire le lien temporaire.

Le journal `/root/.local/state/hermes-home-903/journal.json` interdit de rejouer `apply`. Répétition hors ligne : `tests/inventory/test-hyacinth-cutover-hermes-home.py`.

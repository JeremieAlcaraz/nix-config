# hermes-config sur Hyacinth (infra#902, #903)

La personnalité (`SOUL.md`) et les skills de Hermes vivent dans le dépôt privé `jeremiealcaraz/hermes-config`. Sa seule copie de travail est **`HERMES_HOME` lui-même**, `/root/.hermes` sur Hyacinth, l'emplacement par défaut de Hermes.

- Le `.gitignore` du dépôt est une liste blanche : tout est ignoré sauf `.gitignore`, `README.md`, `SOUL.md` et les skills listés dans `skills/.versioned-skills`. `config.yaml`, `.env`, `auth.json`, la mémoire, les sessions et les bases ne peuvent pas entrer dans Git.
- Pas de lien ni de lanceur : `/root/.local/bin/hermes` → `/root/c/hermes-agent/venv/bin/hermes`, qui utilise `~/.hermes` par défaut, comme le gateway.
- Mise en place de la clé de déploiement et du dépôt : `just hyacinth-hermes-config-checkout`. Sur un `HERMES_HOME` restauré depuis Restic, le script rattache Git sur place et ne récupère que les fichiers suivis manquants, sans rien écraser.
- Synchronisation : `just hyacinth-hermes-config-sync` installe `hermes-config-sync.timer` (toutes les 15 min).
  - Hermes modifie ses skills directement. La tâche enregistre les fichiers suivis sous `skills/` et les publie sur `main`, sans branche de revue ni PR.
  - Elle récupère ensuite les changements poussés ailleurs, en avance rapide uniquement.
  - Jamais de rebase, merge, reset ni push forcé : copie divergente, branche autre que `main` ou modifications hors `skills/` bloquant l'avance rapide → l'unité échoue (`systemctl status hermes-config-sync.service`) et rien n'est écrasé.
- **Skills créés sur Hyacinth versionnés automatiquement (infra#904).** À chaque passage, `hermes-config-skills.py` repère les skills locaux : tout dossier `skills/**/SKILL.md` dont le `name` n'est ni dans `skills/.bundled_manifest` (fournis avec Hermes) ni dans `skills/.hub/lock.json` (installés depuis le hub).
  - Il les ajoute au bloc généré `BEGIN local skills … END local skills` du `.gitignore` et au bloc `BEGIN skills locaux` de `skills/.versioned-skills`, puis la synchronisation les commite avec le skill dans le même commit.
  - Les règles écrites à la main hors de ces blocs ne sont jamais modifiées et restent prioritaires (par exemple `github/github-repo-management` limité à son `SKILL.md`).
  - Un skill local supprimé disparaît du dépôt au passage suivant ; l'historique Git le conserve.
  - Garde-fous : chemin limité à `[A-Za-z0-9._-]`, skill de plus de 2 Mo signalé et ignoré, `.gitignore` modifié à la main sans commit → rien n'est ajouté et un avertissement est journalisé.
- Les skills fournis par Hermes ou le hub restent ignorés par Git, même modifiés localement ; ils sont dans `/root/.hermes/skills` à côté des skills versionnés.
- L'outil historique `skill_patch_review` (branches `hermes/skill-patches/*`) est inerte : ses préfixes visent l'ancien chemin `harness/hermes-runtime/skills/`. À retirer de la fork `hermes-agent` lors de la prochaine mise à jour.
- Tests : `bash tests/inventory/test-hermes-config-sync.sh` (nécessite `flock`, donc à lancer sur Linux).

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

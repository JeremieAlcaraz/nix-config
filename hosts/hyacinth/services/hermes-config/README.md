# hermes-config sur Hyacinth (infra#902)

Le harness Hermes vit dans le dépôt privé `jeremiealcaraz/hermes-config`, avec une seule copie de travail : `/root/c/hermes-config` sur Hyacinth.

- `$HERMES_HOME/skills` → `/root/c/hermes-config/skills` ; `/root/.local/bin/hermes` → `scripts/hermes-wrapper`.
- Mise en place du clone et de la clé de déploiement : `just hyacinth-hermes-config-checkout`.
- Synchronisation : `just hyacinth-hermes-config-sync` installe `hermes-config-sync.timer` (toutes les 15 min).
  - Hermes modifie ses skills directement. La tâche enregistre les fichiers suivis sous `skills/` et les publie sur `main`, sans branche de revue ni PR.
  - Elle récupère ensuite les changements poussés ailleurs, en avance rapide uniquement.
  - Jamais de rebase, merge, reset ni push forcé : copie divergente, branche autre que `main` ou modifications hors `skills/` bloquant l'avance rapide → l'unité échoue (`systemctl status hermes-config-sync.service`) et rien n'est écrasé.
- Les skills installés ou livrés par Hermes restent ignorés par Git (liste blanche du `.gitignore`).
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

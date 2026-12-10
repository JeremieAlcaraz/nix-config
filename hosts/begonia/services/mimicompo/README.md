# Begonia — MimiCompo (build privé de Soft UI Lab)

Build complet de Soft UI Lab (dépôt Gitea `jeremiealcaraz/mimicompo`), avec les modules privés absents du site public (recréations Context Map, Thinking, Share Sheet). Il remplace MimiCompo, fusionné dans Soft UI Lab ; le dépôt est archivé et son runtime retiré de Begonia le 2026-12-10.

## Publication

Même service Tailscale privé que MimiCompo : `svc:mimicompo` → `https://host.tailnet.example/` (`ops/tailscale/services.json`, `root@begonia`, port `5173`). Aucun changement Tailscale : le service écoute sur le même port loopback.

Le site public, sans modules privés, reste sur GitHub Pages : https://ui.jeremiealcaraz.com.

## Runtime

- `mimicompo.service` : `serve.py` (bibliothèque standard Python) sert `/srv/mimicompo/current` sur `127.0.0.1:5173`, utilisateur dynamique, lecture seule, repli SPA pour les routes client.
- `mimicompo-sync.timer` (chaque minute) lance `sync.sh` sous l'utilisateur système `mimicompo-sync`, seul propriétaire de `/srv/mimicompo`.
- Ni Node ni build sur Begonia.

## Déploiement automatique

1. Chaque push sur `main` de `jeremiealcaraz/mimicompo` lance `.gitea/workflows/private-build.yml` (runner `large-runner`) : tests, build complet avec les modules privés, puis un commit orphelin unique poussé de force sur la branche `build/private` (fichier `RELEASE` = sha court du source).
2. Sur Begonia, `sync.sh` récupère cette branche avec une **clé de déploiement en lecture seule** propre à ce dépôt (`/etc/mimicompo-sync/git.key`, créée par `install.sh`, jamais copiée ailleurs ; clé publique enregistrée sur Gitea comme « begonia mimicompo-sync (read-only) »). Hôte Gitea épinglé via le `known_hosts` du workspace.
3. Nouvelle release dans `/srv/mimicompo/releases/<sha>/`, bascule atomique de `current`, 3 versions gardées. Délai : environ 1 minute après la fin du build.

Aucun accès entrant vers Begonia, aucun secret dans Gitea Actions (seul le jeton automatique du workflow écrit la branche). Si Begonia est reconstruit : relancer `install.sh` et enregistrer la nouvelle clé publique affichée, puis supprimer l'ancienne sur Gitea.

Secours manuel : `bash scripts/deploy-private.sh` depuis le checkout `~/code/mimicompo` sur Marigold (SSH `root@begonia`).

Revenir à une version précédente : `ln -sfn releases/<sha> /srv/mimicompo/current.new && mv -T /srv/mimicompo/current.new /srv/mimicompo/current` (le prochain build la remplacera). Journal : `journalctl -u mimicompo-sync`.

## Installation et vérification

Sur Begonia en root depuis ce dossier : `bash install.sh` (idempotent), puis `bash check.sh`.

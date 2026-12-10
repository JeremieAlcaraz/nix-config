# Begonia — Soft UI Lab, build privé

Build complet de Soft UI Lab (dépôt Gitea `jeremiealcaraz/soft-ui-lab`), avec les modules privés absents du site public (recréations Context Map, Thinking, Share Sheet). Il remplace MimiCompo, fusionné dans Soft UI Lab ; le dépôt est archivé et son runtime retiré de Begonia le 2026-12-10.

## Publication

Même service Tailscale privé que MimiCompo : `svc:mimicompo` → `https://host.tailnet.example/` (`ops/tailscale/services.json`, `root@begonia`, port `5173`). Aucun changement Tailscale : le service écoute sur le même port loopback.

Le site public, sans modules privés, reste sur GitHub Pages : https://ui.jeremiealcaraz.com.

## Runtime

- `soft-ui-lab.service` : `serve.py` (bibliothèque standard Python) sert `/srv/soft-ui-lab/current` sur `127.0.0.1:5173`, utilisateur dynamique, lecture seule, repli SPA pour les routes client.
- `soft-ui-lab-sync.timer` (chaque minute) lance `sync.sh` sous l'utilisateur système `soft-ui-lab-sync`, seul propriétaire de `/srv/soft-ui-lab`.
- Ni Node ni build sur Begonia.

## Déploiement automatique

1. Chaque push sur `main` de `jeremiealcaraz/soft-ui-lab` lance `.gitea/workflows/private-build.yml` (runner `large-runner`) : tests, build complet avec les modules privés, puis un commit orphelin unique poussé de force sur la branche `build/private` (fichier `RELEASE` = sha court du source).
2. Sur Begonia, `sync.sh` récupère cette branche avec une **clé de déploiement en lecture seule** propre à ce dépôt (`/etc/soft-ui-lab-sync/git.key`, créée par `install.sh`, jamais copiée ailleurs ; clé publique enregistrée sur Gitea comme « begonia soft-ui-lab-sync (read-only) »). Hôte Gitea épinglé via le `known_hosts` du workspace.
3. Nouvelle release dans `/srv/soft-ui-lab/releases/<sha>/`, bascule atomique de `current`, 3 versions gardées. Délai : environ 1 minute après la fin du build.

Aucun accès entrant vers Begonia, aucun secret dans Gitea Actions (seul le jeton automatique du workflow écrit la branche). Si Begonia est reconstruit : relancer `install.sh` et enregistrer la nouvelle clé publique affichée, puis supprimer l'ancienne sur Gitea.

Secours manuel : `bash scripts/deploy-private.sh` depuis le checkout `soft-ui-lab` sur Marigold (SSH `root@begonia`).

Revenir à une version précédente : `ln -sfn releases/<sha> /srv/soft-ui-lab/current.new && mv -T /srv/soft-ui-lab/current.new /srv/soft-ui-lab/current` (le prochain build la remplacera). Journal : `journalctl -u soft-ui-lab-sync`.

## Installation et vérification

Sur Begonia en root depuis ce dossier : `bash install.sh` (idempotent), puis `bash check.sh`.

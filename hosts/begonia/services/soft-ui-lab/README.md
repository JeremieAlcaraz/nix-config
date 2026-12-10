# Begonia — Soft UI Lab, build privé

Build complet de Soft UI Lab (dépôt Gitea `jeremiealcaraz/soft-ui-lab`), avec les modules privés absents du site public (recréations Context Map, Thinking, Share Sheet). Il remplace MimiCompo, fusionné dans Soft UI Lab puis archivé.

## Publication

Même service Tailscale privé que MimiCompo : `svc:mimicompo` → `https://host.tailnet.example/` (`ops/tailscale/services.json`, `root@begonia`, port `5173`). Aucun changement Tailscale : le service écoute sur le même port loopback.

Le site public, sans modules privés, reste sur GitHub Pages : https://ui.jeremiealcaraz.com.

## Runtime

- `soft-ui-lab.service` : `serve.py` (bibliothèque standard Python) sert `/srv/soft-ui-lab/current` sur `127.0.0.1:5173`, utilisateur dynamique, lecture seule, repli SPA pour les routes client.
- Ni Node ni build sur Begonia : le build est fait sur le poste de travail.

## Déploiement

Depuis le checkout `soft-ui-lab` sur Marigold : `bash scripts/deploy-private.sh`. Le script construit le site, l'envoie dans `/srv/soft-ui-lab/releases/<sha>/` par SSH (`root@begonia`), bascule le lien `current` de façon atomique et garde les 3 dernières versions. Aucun redémarrage.

Revenir à la version précédente : `ln -sfn releases/<sha> /srv/soft-ui-lab/current` sur Begonia.

## Installation et vérification

Première installation, sur Begonia en root depuis ce dossier, après un premier déploiement : `bash install.sh`. Il installe l'unité, arrête et désactive `mimicompo.service` (unité, checkout et données conservés), démarre `soft-ui-lab.service` puis lance `check.sh`.

Revenir à MimiCompo : `systemctl disable --now soft-ui-lab.service && systemctl enable --now mimicompo.service`.

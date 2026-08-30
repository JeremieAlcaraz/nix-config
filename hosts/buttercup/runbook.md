# Runbook Buttercup / Mimibook

## Reconstruction

1. Vérifier le commit source épinglé et exécuter `just host-provision buttercup`.
2. Après validation humaine du plan machine, provisionner avec l’auth key Tailscale fournie par fichier.
3. Vérifier l’identité avec `just host-check buttercup` ; avant le premier déploiement, l’échec applicatif est attendu.
4. Exécuter `just host-apply buttercup` et revoir le commit, les versions Node/Typst, les paquets et l’unité systemd.
5. Après approbation séparée, exécuter `just host-apply buttercup apply`.
6. Restaurer `/var/lib/mimibook` si une sauvegarde certifiée existe, selon `services/mimibook/backup/README.md`.
7. Lancer `just host-check buttercup`.
8. Publier ensuite seulement le VIP `svc:mimibook` avec le workflow Tailscale déclaré.
9. Synchroniser enfin la page Notion Machines par son plan/hash dédié.

## Déploiement applicatif

Le helper natif Daisy clone exactement `MIMIBOOK_SOURCE_REF`, vérifie les archives Node.js et Typst par SHA-256, installe les dépendances verrouillées, exécute `scripts/prepare_mimibook_runtime.py`, installe `mimibook.service`, puis lance le check local. Il conserve la release précédente pour rollback en cas d’échec post-swap.

Le service tourne sous l’utilisateur non-login `mimibook`. Il écoute seulement sur loopback. `PDF_REVIEW_CHAT_ENABLED=false` évite de fabriquer un secret ou de réutiliser un profil Pi personnel sur le serveur.

## Vérifications et diagnostic

```bash
just host-check buttercup
ssh root@buttercup 'systemctl status mimibook.service --no-pager'
ssh root@buttercup 'journalctl -u mimibook.service --since=-30m --no-pager'
ssh root@buttercup 'curl -fsS http://127.0.0.1:8765/__health'
```

Le check confirme systemd, les versions épinglées, les artefacts des deux outils, les routes racine/review/cover, l’écoute loopback et l’absence de runtime OCI.

## Rollback applicatif

En cas d’échec pendant le déploiement, le helper restaure automatiquement `/opt/daisy-apps/mimibook/.previous-app` et les anciennes unités. Si l’échec survient après une perte de transport SSH, ne pas relancer aveuglément : vérifier d’abord `.last-native-node-deploy`, le service et `just host-check buttercup`.

## Sauvegarde

Le backup reste volontairement `configured: false`. Ne pas présenter `/var/lib/mimibook` comme protégé avant l’ajout d’une stratégie déclarative et d’une preuve de restauration.

## Destruction

La destruction du CT, des données, de l’identité Tailscale ou de la page Notion exige une demande explicite distincte. Elle ne fait partie d’aucune convergence normale.

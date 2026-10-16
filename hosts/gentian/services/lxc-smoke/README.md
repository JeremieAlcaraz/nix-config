# LXC smoke — aucun runtime applicatif

Fixture live temporaire pour agents#150, runtime `none`. Aucun processus applicatif, port, donnée persistante ou fournisseur applicatif ; revue de dépendances complète dans ce périmètre. SSH et Tailscale sont fournis par le provider pour vérifier la frontière machine, sans déploiement supplémentaire.

Le check du host vérifie réellement la configuration, l’identité et les services. Le lab sera intégralement retiré après recette. Aucun backup ou restauration requis pour cette fixture sans données métier.

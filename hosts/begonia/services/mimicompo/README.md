# Begonia — runtime MimiCompo

MimiCompo (catalogue de composants, dépôt Gitea `jeremiealcaraz/mimicompo`) tourne depuis le checkout du workspace `/srv/mimicompo-dev/mimicompo`, avec hot reload.

## Runtime (infra#873)

- Process Compose sous systemd lance Vite et PocketBase, tous deux sur loopback.
- Vite : port `5173`. PocketBase : port local séparé, atteint par un proxy same-origin limité à ses routes (les routes `/api/components/*` de l'application restent servies par Vite).
- Données PocketBase hors checkout : `/var/lib/mimicompo`.
- Le module workspace ne lance aucune application ; ce runtime est déclaré ici, pas dans `capabilities.yaml`.

## Publication (infra#875)

Service Tailscale privé `svc:mimicompo`, sans Funnel ni Cloudflare. Les réglages applicatifs (hôtes autorisés, HMR en WSS, origine publique) relèvent d'une issue du dépôt mimicompo.

## Données et sauvegarde (infra#874)

Migration des données PocketBase depuis Marigold et preuve de restauration à faire. Tant que la restauration n'est pas prouvée, la sauvegarde reste `configured: false` dans l'inventaire.

## État

Déclaration seulement (infra#872). Aucun conteneur, service ni donnée n'existe encore.

# camellia

`camellia` est le host floral du backoffice privé `admin.jeremiealcaraz.com`.

Il remplace progressivement l'ancien nom technique `admin-j12zdotcom` pour garder l'inventaire infra cohérent avec la convention des hosts nommés comme des fleurs.

## Rôle

- CT Proxmox LXC `114` sur `crocus`, provisionné via `pve-ct-provider` depuis le template `seedling` / CT `106`.
- Lifecycle : `production`.
- Sert l'application statique admin j12z depuis `/srv/j12z-admin/current`.
- Termine TLS avec Caddy + DNS challenge Cloudflare.
- Proxy `/api/*` vers Core sur Mimosa via Tailscale.

## Source de vérité

- Inventaire host : `hosts/camellia/inventory.yaml`.
- Host/provisioning/secrets : `~/code/infra/hosts/camellia/`.
- Caddy, synthetic certification config and certificate alerting: `~/code/infra/hosts/camellia/services/j12z-admin/`.
- Custom Caddy build is pinned to Caddy `v2.11.3`, xcaddy `v0.4.6` and `caddy-dns/cloudflare`.
- Build et upload des releases statiques admin : `~/code/j12zdotcom/dev` via `just admin-deploy`.

## Commandes

```bash
cd ~/code/infra

# Crée le CT si absent, puis applique runtime + secrets + Caddy + DNS + alerting
just camellia-apply

# Vérifie Tailscale, Caddy et les endpoints publics
just camellia-check

# Provisioning CT seul
just camellia-provision

# Renommage Tailscale/hostname prudent, sans tailscale reset
just camellia-rename-tailscale
```

## Points de prudence Tailscale

Le renommage doit rester non destructif : ne pas lancer `tailscale up --reset` et ne pas supprimer le node depuis le dashboard pendant l'opération. Le flow attendu utilise l'IP Tailscale existante `192.0.2.20`, renomme l'hostname OS et configure `tailscale set --hostname=camellia`, puis vérifie MagicDNS et SSH.

## Reconstruction attendue

1. `just camellia-provision`
2. `just camellia-rename-tailscale`
3. `just camellia-apply`
4. `just camellia-check`
5. Déployer l'application depuis `j12zdotcom` si nécessaire : `just admin-deploy`

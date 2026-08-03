# Runbook — camellia

## Objectif

Recréer ou réaligner le host admin sans étapes manuelles cachées.

`camellia` est le modèle LXC production déjà aligné avec la convention fleurs : host first-class sous `hosts/camellia/`, parent Proxmox déclaré comme `platform.proxmox_node: crocus`, provider `pve-ct-provider`, et anciens noms conservés dans `legacy_names`.

## Appliquer l'état déclaré

```bash
cd ~/code/infra
just camellia-apply
```

L'apply :

1. retrouve ou provisionne le CT `114` via `pve-ct-provider`,
2. vérifie l'accès Tailscale SSH,
3. installe/vérifie Caddy custom avec Caddy `v2.11.3` et xcaddy `v0.4.6` (jamais `@latest`),
4. déploie les secrets chiffrés via SOPS vers `/etc/j12z-admin`,
5. déploie `hosts/camellia/services/j12z-admin/Caddyfile`,
6. synchronise le DNS Cloudflare `admin.jeremiealcaraz.com -> <IP Tailscale camellia>`,
7. installe le timer d'alerte certificat,
8. recharge Caddy.

Les fichiers Caddy et alerting sont sous `services/j12z-admin/`. L'ancien `apply.sh` les cherchait directement sous `hosts/camellia/`; ce chemin invalide est désormais couvert par un test de reconstruction.

Le token DNS Cloudflare n'est pas propre à Camellia : il est stocké une seule fois sous `cloudflare/jeremiealcaraz_dns_api_token` dans `secrets/common.yaml`, car Mimosa l'utilise également. `hosts/camellia/secrets/camellia.yaml` conserve uniquement les secrets propres à Camellia. Pour une rotation, modifier le secret commun avec SOPS puis valider Camellia et Mimosa sans afficher la valeur.

## Renommer le node Tailscale

```bash
just camellia-rename-tailscale
```

Ce script est volontairement prudent :

- il se connecte par IP Tailscale, pas par l'ancien hostname ;
- il change l'hostname OS ;
- il utilise `tailscale set --hostname=camellia` quand disponible ;
- il ne fait pas de `tailscale up --reset` ;
- il vérifie ensuite `tailscale status --self` et `tailscale ssh root@camellia`.

## Vérifier

```bash
just camellia-check
```

L'inventaire déclaratif est dans `hosts/camellia/inventory.yaml` et doit rester cohérent avec `ops/proxmox/crocus-lxc-inventory.md`.

Résultats attendus :

- Tailscale SSH répond ;
- `systemctl is-active caddy` retourne `active` ;
- `/` retourne HTTP 200 ;
- `/api/health` retourne HTTP 200 ;
- `/api/me/wallet` retourne HTTP 401, pas 502.

## Rollback rapide Caddy

Le script `apply.sh` sauvegarde le Caddyfile distant avant remplacement :

```txt
/etc/caddy/Caddyfile.bak.<timestamp>
```

Pour rollback manuel si nécessaire :

```bash
tailscale ssh root@192.0.2.20 'cp /etc/caddy/Caddyfile.bak.<timestamp> /etc/caddy/Caddyfile && systemctl reload caddy'
```

## Politique lifecycle Proxmox

Camellia utilise `onboot: true` et `protection: true`. Au reboot de Crocus, Caddy peut démarrer avant Tailscale, Mimosa ou les endpoints externes ; ses checks doivent donc distinguer une dépendance temporairement indisponible d'un échec permanent. La convergence de ces deux flags ne redémarre ni le CT ni Caddy.

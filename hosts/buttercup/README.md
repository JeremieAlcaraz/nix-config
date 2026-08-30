# Buttercup

Buttercup est le LXC Debian durable qui héberge **Mimibook** : une entrée commune vers PDF Review et Book Cover. Le service écoute uniquement sur `127.0.0.1:8765`; sa publication tailnet prévue est `https://host.tailnet.example/` via le golden path Tailscale séparé.

## Contrat

- Proxmox : Daisy, CT `156`, stockage `local-zfs` ;
- ressources : 2 vCPU, 2 Gio RAM, 2 Gio swap, 20 Gio disque ;
- runtime : Node.js 22.14.0 natif, process unique sous systemd ;
- source applicative : commit immuable dans `services/mimibook/release.conf` ;
- état durable : `/var/lib/mimibook` ;
- accès d’administration : Tailscale SSH uniquement ;
- démarrage automatique : oui ; protection Proxmox : non ;
- backup : requis, non configuré tant qu’une restauration réelle n’est pas prouvée ;
- chat IA distant : désactivé, car aucun credential n’est déclaré pour ce host.

## Commandes

```bash
just host-provision buttercup          # plan machine, sans mutation
just host-provision buttercup apply    # après approbation explicite
just host-apply buttercup              # plan de déploiement applicatif
just host-apply buttercup apply        # après approbation séparée
just host-check buttercup              # vérification read-only
```

Le provisioning, le déploiement applicatif, la publication Tailscale, la synchronisation Notion et la configuration du backup sont des mutations distinctes.

# Buttercup

Buttercup est le LXC Debian durable de **Mimibook**, workspace live canonique : une entrée commune vers PDF Review et Book Cover, synchronisée automatiquement depuis Marigold. Le service déclaré écoute uniquement sur `127.0.0.1:8765` et sera publié séparément à `https://host.tailnet.example/`.

## Contrat

- Proxmox : Daisy, CT `156`, stockage `local-zfs` ;
- ressources : 4 vCPU, 4 Gio RAM, 2 Gio swap, 32 Gio disque ;
- source autoritative : `~/code/mimibook` sur Marigold ;
- miroir reconstructible : `/srv/mimibook/repo`, Mutagen `one-way-replica` ;
- runtime : systemd → Process Compose → Hono watch + deux Vite HMR + proxy loopback ;
- état durable : `/var/lib/mimibook` ;
- caches : `/var/cache/mimibook` et chemins ignorés du miroir ;
- accès d’administration : Tailscale SSH uniquement ;
- backup : requis, non configuré tant qu’une restauration réelle n’est pas prouvée ;
- chat IA distant : désactivé, car aucun credential n’est déclaré.

## Commandes repository-first

```bash
just host-provision buttercup          # plan machine, sans mutation
just mimibook-live-prepare             # plan utilisateur et chemins, sans SSH
just mimibook-sync-apply               # plan Mutagen/LaunchAgent, sans mutation
just mimibook-sync-test                # test local avec faux transports
just host-apply buttercup               # plan runtime live, sans SSH
just mimibook-runtime-test              # fixture runtime offline
```

Après chaque approbation runtime distincte :

```bash
just host-provision buttercup apply
just mimibook-live-prepare apply
just mimibook-sync-apply apply
just mimibook-sync-smoke
just mimibook-sync-check
just host-apply buttercup apply
just host-check buttercup
just mimibook-runtime-smoke
```

Le runtime applicatif conserve sa propre approbation. La publication Tailscale, Notion et le backup restent les issues infra#738 et #739 et des mutations séparées.

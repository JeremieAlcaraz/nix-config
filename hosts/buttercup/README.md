# Buttercup

Buttercup est le LXC Debian durable de **Mimibook**, workspace live canonique : une entrée commune vers PDF Review et Book Cover, synchronisée automatiquement depuis Marigold. Le service déclaré écoute uniquement sur `127.0.0.1:8765` et sera publié séparément à `https://host.tailnet.example/`.

## Contrat

- Proxmox : Daisy, CT `156`, stockage `local-zfs` ;
- ressources : 4 vCPU, 4 Gio RAM, 2 Gio swap, 32 Gio disque ;
- code applicatif live autoritatif : `~/code/mimibook` sur Marigold ;
- miroir runtime reconstructible : `/srv/mimibook/repo`, Mutagen `one-way-replica` ;
- propositions éditoriales : dépôt bare `/srv/mimibook/git` et worktrees `/srv/mimibook/workspaces`, alimentés par Gitea sans dépendre de Marigold ;
- runtime : systemd → Process Compose → Hono watch + deux Vite HMR + proxy loopback ;
- état durable : `/var/lib/mimibook` ;
- caches : `/var/cache/mimibook` et chemins ignorés du miroir ;
- accès d’administration : Tailscale SSH uniquement ;
- backup : Restic configuré pour Review Core et étendu aux propositions/worktrees non commités ;
- chat IA distant : désactivé jusqu’à la certification du contrôleur, des previews et de l’acceptation explicite.

## Commandes repository-first

```bash
just host-provision buttercup          # plan machine, sans mutation
just mimibook-live-prepare             # plan utilisateur et chemins, sans SSH
just mimibook-sync-apply               # plan Mutagen/LaunchAgent, sans mutation
just mimibook-sync-test                # test local avec faux transports
just host-apply buttercup               # plan runtime live, sans SSH
just mimibook-runtime-test              # fixture runtime offline
just mimibook-workspace-plan            # plan Git/worktrees, sans SSH
just mimibook-workspace-test            # fixtures isolées offline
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
just mimibook-workspace-apply buttercup
just mimibook-workspace-check
```

Le runtime applicatif, le contrôleur workspace, le credential bot, l’activation du chat, Tailscale, Notion et le backup conservent chacun leur approbation explicite. Le contrôleur n’active jamais le chat et ne modifie jamais le miroir runtime.

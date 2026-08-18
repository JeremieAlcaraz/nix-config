# Bluebell

`bluebell` est le LXC de développement permanent de J12Z Content et KiwiFS. Il reçoit le miroir Mutagen `one-way-replica` du checkout local `~/code/j12zcontent` défini par #722 et héberge le stack systemd/Process Compose/Air/Vite défini par #723.

## Identité

- Hyperviseur : `daisy`
- CTID : `155`
- Environnement : `development`
- OS : Debian 12, LXC non privilégié
- Ressources : 2 vCPU, 2 Gio de RAM, 512 Mio de swap, 20 Gio sur `local-zfs`
- Identité Tailscale : `host.tailnet.example`
- Service de développement : `https://host.tailnet.example` (`svc:dev-content`)
- Accès : Tailscale SSH uniquement
- Démarrage : automatique avec Daisy
- Workload : `services/content-dev/`

## Frontières

```text
~/code/j12zcontent               bluebell                         azalea
source locale autoritative -> miroir runtime de développement production stable
               Mutagen        Air + Vite                 main/release uniquement
```

Bluebell n’est pas un checkout Git autoritatif et ne publie rien en production. Sa disparition ne provoque aucune perte de contenu : le miroir, les dépendances et les caches sont reconstruits depuis Marigold et les déclarations Git.

## Commandes sûres

```bash
just host-provision bluebell        # plan repository-only
just host-apply bluebell            # plan repository-only
just host-check bluebell            # contrôle distant read-only, après création
just content-dev-sync-status         # état du miroir Marigold → Bluebell
just content-dev-sync-check          # LaunchAgent + session + marqueur
just content-dev-runtime-status      # unité et processus Air/Vite
just content-dev-runtime-logs        # journald du runtime
just content-dev-runtime-check       # API, UI, listeners et isolation
```

Les modes `apply` sont explicites. Le provisioning nécessite en plus une auth key Tailscale fournie par fichier local :

```bash
LXC_TAILSCALE_AUTHKEY_FILE=/chemin/local/key \
  just host-provision bluebell apply
```

Cette commande reste interdite avant commit/push de la déclaration et approbation runtime distincte. La première reconstruction utilise ensuite `just host-apply bluebell prerequisites`, installe #722, puis exécute `just host-apply bluebell apply` pour activer Air/Vite.

## État et sauvegarde

Les chemins `/srv/j12zcontent/repo`, `/var/lib/content-dev` et `/var/cache/content-dev` sont reconstructibles. Aucune sauvegarde applicative n’est requise ; Git et le checkout local restent les sources autoritatives.

Aucun secret durable n’est déclaré. L’auth key de bootstrap Tailscale est temporaire, transmise par fichier au provider et n’est jamais stockée dans ce dépôt.

Voir [`runbook.md`](./runbook.md).

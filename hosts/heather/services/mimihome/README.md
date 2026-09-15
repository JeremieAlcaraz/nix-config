# Mimihome sur Heather

## Rôle

Héberger le workspace live privé canonique de recherche de logement avec une boucle HMR rapide, sans transformer Heather en checkout éditable.

```text
Marigold ~/Downloads/mimihome
  -> Mutagen one-way-replica
  -> Heather /srv/mimihome/repo
  -> systemd -> Process Compose
       -> PocketBase 127.0.0.1:8090
       -> assistant  127.0.0.1:8091
       -> Vite HMR  127.0.0.1:5173
```

## Frontières des issues

- infra #779 : identité, inventaire et provisioning du LXC uniquement ;
- infra #780 : miroir Mutagen et marqueur root-owned ;
- infra #781 : versions épinglées, systemd, Process Compose, checks et récupération ;
- infra #782 : snapshot, migration, backup et restore PocketBase ;
- infra #783 : `svc:mimihome`, Tailscale Serve et fiche Notion Machines.

#780 déclare le profil `hosts/marigold/services/mimihome-sync/live-mirror.json`, le bootstrap minimal et le marqueur `.MIMIHOME_MUTAGEN_MIRROR`. Le miroir reste du code reconstructible : il ne démarre rien et n’écrit jamais dans Git.

Cette story ne crée volontairement aucun fichier de runtime ou secret applicatif : les contrats seront ajoutés par #781 après existence du miroir. Le dossier présent ne prétend pas que Mimihome est démarré.

## Chemins prévus

- miroir reconstructible : `/srv/mimihome/repo` ;
- état durable : `/var/lib/mimihome` ;
- base PocketBase : `/var/lib/mimihome/pocketbase` ;
- état agent Pi : `/var/lib/mimihome/agent` ;
- caches et dépendances : `/var/cache/mimihome` et chemins exclus du miroir.

## Sécurité

- tous les listeners applicatifs resteront sur loopback ;
- aucune migration ne sera exécutée au démarrage ou au HMR ;
- `auth.json`, `.env*`, secrets, `pb_data`, `node_modules`, caches et builds seront exclus du miroir ;
- les secrets durables et leurs copies de récupération resteront dans 1Password ;
- aucune valeur secrète n’est déclarée par #779.

## Backup

Le backup est requis mais non configuré. Voir [`backup/README.md`](./backup/README.md). Aucun service ne doit être publié avant un restore isolé réussi.

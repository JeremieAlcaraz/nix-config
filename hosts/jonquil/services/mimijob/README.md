# Mimijob sur Jonquil

## Rôle

Héberger le workspace live privé de suivi des offres d’emploi avec une boucle HMR rapide, sans transformer Jonquil en checkout éditable.

```text
Marigold ~/Downloads/mimijob
  -> Mutagen one-way-replica
  -> Jonquil /srv/mimijob/repo
  -> systemd -> Process Compose
       -> PocketBase 127.0.0.1:8092
       -> assistant  127.0.0.1:8093
       -> Vite HMR  127.0.0.1:5174
```

## Frontières des issues

- infra #786 : identité, inventaire et provisioning du LXC uniquement ;
- infra #787 : miroir Mutagen et marqueur root-owned ;
- infra #788 : versions épinglées, systemd, Process Compose et récupération ;
- infra #789 : import atomique du snapshot PocketBase ;
- infra #790 : backup Restic et restore isolé ;
- infra #791 : `svc:mimijob` et Tailscale Serve privé ;
- infra #792 : fiche Notion Machines.

Cette issue ne crée volontairement aucun runtime ou secret applicatif. Le dossier présent établit l’identité du workload sans prétendre que Mimijob est déployé.

## Chemins prévus

- miroir reconstructible : `/srv/mimijob/repo` ;
- état durable : `/var/lib/mimijob` ;
- base PocketBase : `/var/lib/mimijob/pocketbase` ;
- état agent Pi : `/var/lib/mimijob/agent` ;
- caches et dépendances : `/var/cache/mimijob` et chemins exclus du miroir.

## Sécurité

- tous les listeners applicatifs resteront sur loopback ;
- aucune migration ne sera exécutée au démarrage ou au HMR ;
- `.git`, `.env*`, secrets, `pb_data`, `node_modules`, caches, builds et logs seront exclus du miroir ;
- aucun secret durable n’est déclaré ou transporté par #786 ;
- aucune publication publique ou Funnel n’est autorisé.

## Backup

Le backup est requis mais non configuré. Voir [`backup/README.md`](./backup/README.md). Aucun service ne doit être publié avant un restore isolé réussi.

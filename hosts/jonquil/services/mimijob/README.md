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

#788 déclare un runtime development-shaped supervisé : systemd maintient Process Compose, qui supervise PocketBase, l’assistant Pi et Vite. Les outils sont épinglés sous `/opt/infra/mimijob`, les dépendances vivent sous `/var/cache/mimijob` et le code reste la réplique Mutagen non éditable.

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

## Runtime #788

```bash
just mimijob-clover-credential
just mimijob-runtime-apply
just mimijob-runtime-check
just mimijob-runtime-smoke
```

Les commandes de mutation restent dry-run ou bloquées avant approbation explicite. Le service écoute uniquement sur `127.0.0.1:5174`, `127.0.0.1:8092` et `127.0.0.1:8093`. Le credential modèle transite par systemd, l’état Pi ne contient aucun `auth.json`, et le démarrage normal ne dispose d’aucune autorisation de migration.

Le runtime peut créer un socle PocketBase vide pour son healthcheck mais n’importe aucune donnée personnelle. Le snapshot validé, son rollback et les migrations explicites appartiennent à #789.

### Certification live du 2026-09-18

- service `mimijob.service` actif et activé au boot ;
- Node `22.23.1`, pnpm `10.32.1`, Process Compose `1.116.0` et PocketBase `0.40.3` vérifiés ;
- healthchecks PocketBase, assistant et Vite réussis sur loopback ;
- routage PocketBase et assistant vérifié via l’origine Vite ;
- HMR configuré pour `wss://host.tailnet.example:443` et reload local observé ;
- credential Clover installé en `root:root 0600`, consommé par `LoadCredential`, Luna annoncée par Clover ;
- état Pi durable sans `auth.json`, auth SDK transitoire sous `/run/mimijob` ;
- service fonctionnel avec Mutagen en pause ;
- redémarrage systemd et récupération indépendante de Vite, assistant et PocketBase réussis ;
- aucun import personnel, migration applicative, superuser, backup, Serve ou objet Notion créé.

## Backup

Le backup est requis mais non configuré. Voir [`backup/README.md`](./backup/README.md). Aucun service ne doit être publié avant un restore isolé réussi.

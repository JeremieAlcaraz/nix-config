# MimiRelation sur Jasmine

Jasmine est le host personnel canonique de MimiRelation. Le code reste édité exclusivement dans `~/code/relation` sur Marigold puis sera répliqué en `one-way-replica` vers `/srv/mimirelation/repo` par infra #735. Jasmine exécute la dernière réplique disponible, même lorsque Marigold est hors ligne.

## Frontières

| Élément | Chemin | Propriétaire | Durabilité |
|---|---|---|---|
| Miroir source | `/srv/mimirelation/repo` | Mutagen / `mimirelation` | reconstructible, non sauvegardé |
| Données PocketBase | `/var/lib/mimirelation/pb_data` | `mimirelation` | persistantes, backup requis |
| Métadonnées runtime | `/var/lib/mimirelation/runtime` | `mimirelation` | reconstructibles |
| Caches et dépendances | `/var/cache/mimirelation` | `mimirelation` | reconstructibles |

Le bootstrap de cette story crée uniquement l’utilisateur non-login et ces frontières vides. Il ne synchronise aucun code, n’installe aucun runtime, ne restaure aucune donnée et ne publie aucun service.

## Contrat futur

- infra #735 : session Mutagen Marigold → Jasmine et marqueur de miroir immuable ;
- infra #732 : Node.js, PocketBase, Process Compose, systemd, Vite HMR et checks runtime ;
- infra #733 : transfert du snapshot, Restic et restore isolé ;
- infra #734 : publication privée `svc:mimirelation` sur `https://host.tailnet.example`.

Le profil applicatif autoritatif est `process-compose.mimirelation.yml` dans le repository Relation. Vite et PocketBase resteront loopback-only. Le worker de capture AI reste sur Marigold.

## Commandes host

```bash
just host-provision jasmine
just host-apply jasmine
just host-check jasmine
```

Toutes les mutations sont explicitement confirmées. L’apply host ne doit jamais créer de session Mutagen, démarrer MimiRelation, restaurer `pb_data`, modifier Tailscale ou synchroniser Notion.

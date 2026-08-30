# Mimibook sur Buttercup

Cette déclaration prépare le workspace live Mimibook synchronisé depuis l’unique checkout Git de Marigold.

## Miroir source

```text
Marigold:  ~/code/mimibook
Buttercup: /srv/mimibook/repo
Mode:      Mutagen one-way-replica
```

`prepare-mirror.sh` crée l’utilisateur non-login `mimibook` ainsi que le miroir, les caches et l’état durable. Le contrôleur [`../../../../marigold/services/mimibook-sync/`](../../../../marigold/services/mimibook-sync/) installe ensuite le marqueur `.MIMIBOOK_MUTAGEN_MIRROR` root-owned mode `0444` et synchronise les sources avec les modes `0644/0755`.

Marigold reste autoritatif. Le miroir est reconstructible et ne doit jamais être édité. Mutagen ne committe et ne pousse jamais Git.

## Frontières de données

- source reconstructible : `/srv/mimibook/repo` ;
- dépendances et caches : `/var/cache/mimibook` et chemins ignorés du miroir ;
- état durable Review Core : `/var/lib/mimibook` ;
- publication prévue : `svc:mimibook`, gérée séparément ;
- secrets : aucun ; le chat IA restera désactivé par défaut.

`.git`, `.env*`, secrets, `node_modules`, bases SQLite, caches, logs et sorties générées sont exclus du miroir. Les fichiers ignorés côté Buttercup sont conservés entre les synchronisations.

## Phase suivante

L’issue infra#737 remplacera le contrat de release natif historique (`release.conf`, unité statique et helper de déploiement) par systemd → Process Compose → Hono watch + deux Vite HMR + proxy loopback. Ces fichiers historiques ne doivent pas être appliqués entre-temps.

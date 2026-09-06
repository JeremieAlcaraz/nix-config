# Audit de consolidation Content sur Bluebell

Cet audit en lecture seule documente l'état observé pour l'Epic #752 avant toute mutation de runtime, de données, de Tailscale, de Notion ou de Proxmox.

> **Archive d’état pré-#761.** La cible déclarative courante sépare désormais le code Mutagen sous `/srv/j12zcontent/repo` du workspace Git durable `/var/lib/content/repo`; voir `hosts/bluebell/runbook.md`. Les observations ci-dessous restent conservées comme preuve historique du rollback.

## Décision d'autorité

- Le checkout `~/code/j12zcontent` sur Marigold et son historique Git restent l'unique source éditable.
- Le miroir Bluebell reste une réplique Mutagen `one-way-replica`, reconstructible et sans dépôt Git.
- Le runtime canonique Bluebell sert le contenu en lecture seule. Les écritures distantes doivent échouer explicitement au lieu de modifier une réplique susceptible d'être écrasée.
- Seuls l'index et le verrou KiwiFS isolés sous `/var/lib/content` restent inscriptibles. Ils sont montés dans le namespace systemd au-dessus de la réplique, dérivés et reconstructibles.
- Les deux modifications Markdown locales préexistantes observées dans le checkout J12Z Content doivent être préservées pendant toute la migration.

## Classification des chemins

| Host | Chemin | Classification | Traitement cible |
|---|---|---|---|
| Marigold | `~/code/j12zcontent/content` | source autoritative Git | éditable localement, jamais remplacée par un état distant |
| Bluebell | `/srv/j12zcontent/repo` | miroir reconstructible | Mutagen one-way uniquement |
| Bluebell | `/srv/j12zcontent/repo/content` | réplique de la source | lecture seule dans le namespace systemd |
| Bluebell | `/var/lib/content/kiwi-state` et `server.lock` | index et verrou dérivés | montés dans le namespace runtime, reconstruction possible |
| Bluebell | `/var/lib/content-dev` | métadonnées runtime de rollback | reconstructible, sans backup applicatif |
| Bluebell | `/var/cache/content-dev` | caches Go/npm/Vite | reconstructible, sans backup |
| Azalea | `/opt/daisy-apps/content/knowledge` | checkout Git de publication | reconstructible depuis Git |
| Azalea | `/opt/daisy-apps/content/serve-root` et `serve-root-releases` | releases filtrées | reconstructibles depuis un commit validé |
| Azalea | `/opt/daisy-apps/content/kiwi-state` | état/index KiwiFS | conservé dans le backup jusqu'au retrait |
| Azalea | `/opt/daisy-apps/content/surreal` | état dérivé | sauvegardé actuellement, reconstruction possible |

## État observé

- Azalea est le CT 128 sur Daisy, actif, et annonce encore `svc:content` sur le port loopback 3011.
- Bluebell est le CT 155 sur Daisy, actif et démarré au boot, avec Air/Vite et `svc:dev-content` sur le port loopback 5174.
- Les URL privées `content` et `dev-content`, leurs API et TLS répondent.
- Le dernier backup Restic Content observé est réussi et le repository conserve plusieurs snapshots récents. Un restore isolé reste obligatoire avant l'arrêt d'Azalea.
- Le check Bluebell runtime passe. La session Mutagen est connectée, mais son ignore historique `data` dérive désormais du socle partagé `/data`; sa recréation nécessite une approbation miroir séparée.
- Le check applicatif Azalea échoue localement sur son assertion de page racine alors que l'URL canonique et l'API répondent en HTTP 200. Cette divergence doit être résolue ou expliquée avant le retrait.
- Aucun Funnel ni publication publique ne fait partie de la cible.

## Séquence sûre

1. Converger les déclarations Git sans mutation runtime.
2. Appliquer le runtime Bluebell uniquement après approbation explicite.
3. Tester les refus create/update/delete et comparer les checksums avant/après.
4. Certifier reload Go, HMR, récupération et dernière réplique.
5. Basculer `svc:content`, puis retirer `svc:dev-content` avec une approbation Tailscale dédiée.
6. Vérifier backup et restore isolé, retirer le pipeline artefact, puis arrêter Azalea pour observation.
7. Détruire Azalea et synchroniser Notion uniquement après deux approbations distinctes.

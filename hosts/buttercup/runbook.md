# Runbook Buttercup / Mimibook

## Reconstruction

1. Revoir puis approuver séparément `just host-provision buttercup`.
2. Provisionner Buttercup avec l’auth key Tailscale fournie par fichier.
3. Vérifier l’identité ; l’échec applicatif est attendu avant les étapes suivantes.
4. Revoir `just mimibook-live-prepare`, puis approuver séparément `just mimibook-live-prepare apply` afin de créer uniquement l’utilisateur et les chemins vides.
5. Revoir `just mimibook-sync-apply`, puis approuver séparément `just mimibook-sync-apply apply` sur Marigold.
6. Exécuter `just mimibook-sync-smoke` et `just mimibook-sync-check` pour certifier le miroir.
7. Converger le runtime live de l’issue infra#737 seulement après sa propre revue et approbation.
8. Restaurer `/var/lib/mimibook` si une sauvegarde certifiée existe.
9. Publier ensuite seulement `svc:mimibook`, puis synchroniser Notion par leurs workflows dédiés.

## Miroir applicatif

Le checkout `~/code/mimibook` de Marigold est répliqué vers `/srv/mimibook/repo` en `one-way-replica`. Le marqueur `.MIMIBOOK_MUTAGEN_MIRROR` rappelle que Buttercup n’est ni un checkout Git ni une surface d’édition. Les dépendances et sorties générées sont ignorées et conservées côté beta ; Review Core reste hors miroir sous `/var/lib/mimibook`.

Les anciens fichiers de release statique sont conservés temporairement comme état intermédiaire repository-first. Ils seront remplacés par le runtime live dans infra#737 et ne doivent pas être appliqués avant cette migration.

## Vérifications et diagnostic

Avant infra#737 :

```bash
just mimibook-sync-status
just mimibook-sync-check
ssh root@buttercup 'stat -c "%U:%G:%a %n" /srv/mimibook/repo /srv/mimibook/repo/.MIMIBOOK_MUTAGEN_MIRROR'
```

Le check Mutagen confirme les deux endpoints connectés, le mode `one-way-replica`, l’owner/groupe `mimibook`, les permissions et toutes les exclusions. Le futur `host-check buttercup` complet restera rouge tant que le runtime infra#737 n’est pas convergé.

## Récupération du miroir

Une session existante se répare d’abord avec `resume`, `flush` puis `check`. La recréation de session ou la suppression de `/srv/mimibook/repo` peut supprimer du contenu beta et exige donc une analyse et une approbation distinctes. Le miroir, ses dépendances et ses caches ne remplacent jamais Git ni le backup de `/var/lib/mimibook`.

## Sauvegarde

Le backup reste volontairement `configured: false`. Ne pas présenter `/var/lib/mimibook` comme protégé avant l’ajout d’une stratégie déclarative et d’une preuve de restauration.

## Destruction

La destruction du CT, des données, de l’identité Tailscale ou de la page Notion exige une demande explicite distincte. Elle ne fait partie d’aucune convergence normale.

# Runbook Buttercup / Mimibook

## Reconstruction

1. Revoir puis approuver séparément `just host-provision buttercup`.
2. Provisionner Buttercup avec l’auth key Tailscale fournie par fichier.
3. Vérifier l’identité ; l’échec applicatif est attendu avant les étapes suivantes.
4. Revoir `just mimibook-live-prepare`, puis approuver séparément `just mimibook-live-prepare apply` afin de créer uniquement l’utilisateur et les chemins vides.
5. Revoir `just mimibook-sync-apply`, puis approuver séparément `just mimibook-sync-apply apply` sur Marigold.
6. Exécuter `just mimibook-sync-smoke` et `just mimibook-sync-check` pour certifier le miroir.
7. Revoir `just host-apply buttercup`, puis approuver séparément `just host-apply buttercup apply` pour converger le runtime live.
8. Exécuter `just host-check buttercup`, puis `just mimibook-runtime-smoke` pour certifier routes, rebuild et récupération des superviseurs.
9. Restaurer `/var/lib/mimibook` et, pour un snapshot format 2, le dépôt/worktrees de propositions si une sauvegarde certifiée existe.
10. Revoir `just mimibook-workspace-plan`, puis approuver séparément `just mimibook-workspace-apply buttercup` pour installer le contrôleur sans credential et sans activer le chat.
11. Créer séparément le bot Gitea limité à `copilot/*`, ajouter son secret via SOPS après approbation, puis exécuter `just mimibook-workspace-check`.
12. Publier ensuite seulement `svc:mimibook`, puis synchroniser Notion par leurs workflows dédiés.
13. N’activer le chat qu’après les stories produit #195 à #197 et la certification #198.

## Miroir applicatif

Le checkout `~/code/mimibook` de Marigold est répliqué vers `/srv/mimibook/repo` en `one-way-replica`. Le marqueur `.MIMIBOOK_MUTAGEN_MIRROR` rappelle que Buttercup n’est ni un checkout Git ni une surface d’édition. Les dépendances et sorties générées sont ignorées et conservées côté beta ; Review Core reste hors miroir sous `/var/lib/mimibook`.

Le runtime live utilise directement le profil `process-compose.mimibook.yaml` synchronisé. Il ne clone aucun dépôt et ne déploie aucun artefact sous `/opt/daisy-apps/mimibook/app`.

Le contrôleur de propositions est une frontière séparée. Il maintient un dépôt bare sous `/srv/mimibook/git`, un worktree borné par proposition sous `/srv/mimibook/workspaces` et un socket Unix local. Le service `mimibook-git` possède seul l’environnement de credential ; le Copilot ne reçoit ni token ni droit d’écrire dans le miroir.

## Vérifications et diagnostic

```bash
just mimibook-sync-status
just mimibook-sync-check
just host-check buttercup
just mimibook-runtime-smoke
just mimibook-workspace-test
just mimibook-workspace-check
```

Le check Mutagen valide le miroir. Le check host valide systemd, les quatre processus, les versions épinglées, les routes et l’isolation loopback. Le smoke déclenche un rebuild PDF puis prouve la récupération d’un enfant par Process Compose et de Process Compose par systemd.

## Récupération du miroir

Une session existante se répare d’abord avec `resume`, `flush` puis `check`. La recréation de session ou la suppression de `/srv/mimibook/repo` peut supprimer du contenu beta et exige donc une analyse et une approbation distinctes. Le miroir, ses dépendances et ses caches ne remplacent jamais Git ni le backup de `/var/lib/mimibook`.

## Sauvegarde

Restic protège Review Core. Le staging format 2 ajoute le dépôt bare, les worktrees non commités et l’état du contrôleur après arrêt cohérent des deux services. Le miroir Mutagen et le credential Gitea restent exclus. La restauration live de ces nouvelles données devra être certifiée avant l’activation du chat.

## Destruction

La destruction du CT, des données, de l’identité Tailscale ou de la page Notion exige une demande explicite distincte. Elle ne fait partie d’aucune convergence normale.

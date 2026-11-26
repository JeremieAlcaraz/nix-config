# Primrose — sauvegarde du workspace de développement

Ce contrat concerne le checkout `/srv/cal-worker-dev/cal-worker`, ses sessions et son profil Pi de développement, pas les données ou les sauvegardes de `cal-worker.service`.

Se référer au [module commun de workspace](../../../../docs/reference/remote-workspace-runtime.md#backup-restic-et-restauration-probante). `just workspace backup primrose cal-worker` crée un snapshot dans le dépôt Restic local dédié. Utiliser l'identifiant complet avec `just workspace restore-check primrose cal-worker --snapshot <id-complet>` ; la vérification restaure dans un répertoire isolé et vérifie le manifeste et Git, sans remplacer le checkout. Préserver la copie de travail de Marigold jusqu'à cette vérification.

Le dépôt de sauvegarde local protège contre des erreurs de workspace, pas contre la perte du CT. La copie hors hôte et sa rétention ne sont pas implicites. Les credentials de travail, le mot de passe Restic et les secrets de production ne font pas partie du snapshot du workspace.

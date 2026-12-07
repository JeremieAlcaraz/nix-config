# Begonia — sauvegarde du workspace mimicompo

Ce contrat concerne le checkout `/srv/mimicompo-dev/mimicompo`, ses sessions et son profil Pi, pas les données PocketBase de `/var/lib/mimicompo` (traitées par infra#874).

Se référer au [module commun de workspace](../../../../docs/reference/remote-workspace-runtime.md#backup-restic-et-restauration-probante). `just workspace backup begonia mimicompo` crée un snapshot dans le dépôt Restic local `/var/lib/workspace-restic/mimicompo`. Vérifier avec `just workspace restore-check begonia mimicompo --snapshot <id-complet>`, qui restaure dans un répertoire isolé sans remplacer le checkout.

Le dépôt local protège contre les erreurs de workspace, pas contre la perte du CT. La copie hors hôte n'est pas implicite. Les credentials et le mot de passe Restic ne font pas partie du snapshot.

# Auto-déploiement Poppy sur `release.conf`

## Objectif

Éviter l'oubli manuel de `just poppy-apply` après merge d'une PR qui ne fait qu'un bump d'image immutable.

Le workflow `.gitea/workflows/poppy-auto-deploy-release.yml` déclenche automatiquement:

1. `scripts/poppy/apply-from-magnolia.sh dry-run`
2. `scripts/poppy/apply-from-magnolia.sh apply`
3. `scripts/poppy/check.sh`

## Quand ça se déclenche

- `push` sur `main`
- seulement si un fichier match:
  - `hosts/poppy/apps/*/release.conf`

`workflow_dispatch` force l'exécution (utile pour test/rattrapage).

## Secrets requis (Gitea Actions)

- `POPPY_SSH_KEY`: clé privée SSH autorisée sur `poppy`
- `SOPS_AGE_KEY`: clé age permettant de déchiffrer `secrets/poppy.yaml`
- `POPPY_SSH_KNOWN_HOSTS` (optionnel): contenu known_hosts pour `poppy`

## Rollback

Rollback applicatif = revert de la référence d'image dans le `release.conf` concerné, merge PR, puis le workflow rejoue automatiquement.

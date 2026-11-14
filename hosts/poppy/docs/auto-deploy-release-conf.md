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

Le runner Gitea `dandelion` doit conserver les tags Tailscale suivants pour que Tailscale SSH autorise le deploy vers Poppy:

- `tag:newmachine` pour les services déjà publiés depuis dandelion
- `tag:github-actions` pour les jobs Gitea Actions qui SSH vers `poppy`

La règle SSH correspondante est synchronisée depuis `ops/tailscale/services.json` (`sshGrants`).

- `POPPY_SSH_KEY_B64` (recommandé): clé privée SSH autorisée sur `poppy`, encodée en base64
- `POPPY_SSH_KEY` (fallback): clé privée SSH en texte brut
- `SOPS_AGE_KEY`: clé age permettant de déchiffrer `hosts/poppy/secrets/poppy.yaml`
- `POPPY_SSH_KNOWN_HOSTS` (optionnel): contenu known_hosts pour `poppy`

Pour générer une clé CI dédiée:

```bash
ssh-keygen -t ed25519 -f ~/.ssh/poppy-ci -C "gitea-actions-poppy" -N ""
cat ~/.ssh/poppy-ci.pub | ssh root@poppy 'umask 077; mkdir -p ~/.ssh; cat >> ~/.ssh/authorized_keys'
base64 -i ~/.ssh/poppy-ci | pbcopy
```

Coller le contenu du presse-papier dans le secret `POPPY_SSH_KEY_B64`.

## Rollback

Rollback applicatif = revert de la référence d'image dans le `release.conf` concerné, merge PR, puis le workflow rejoue automatiquement.

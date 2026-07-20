# Stratégie registry images immuables (Poppy)

## Objectif
Standardiser le déploiement des apps Poppy avec des images conteneur publiées sur **Gitea Container Registry**, puis consommées de façon **immuable** via `tag + digest`.

Pour la recette opératoire complète à suivre par un agent AI, voir: [`golden-recipe-gitea-registry-app.md`](./golden-recipe-gitea-registry-app.md).

Pour le cas concret du fork Memos déjà en production sur Poppy, voir: [`memos-fork-release-workflow.md`](./memos-fork-release-workflow.md).

## Principes

1. **Séparation app / infra**
   - Code applicatif: repo Gitea dédié (ex: `inspiration`).
   - Infra d'exploitation: `infra` (`compose`, `systemd`, `env`, `backup`, `runbook`).

2. **Build uniquement en CI**
   - Interdit de builder en prod sur `poppy`.
   - Le service systemd fait `pull` + `up` (sans `--build`).

3. **Déploiement immuable**
   - `compose.yml` référence l'image avec:
     - un tag lisible (ex: `v1.4.2`)
     - un digest immuable (ex: `@sha256:...`)
   - Exemple:
     - `host.tailnet.example/jeremiealcaraz/inspiration:v1.4.2@sha256:abcd...`

4. **Rollback déterministe**
   - Rollback = revenir au digest N-1 dans `compose.yml` + `just poppy-apply`.

---

## Convention de nommage

- Registry host: `host.tailnet.example`
- Namespace: owner Gitea (ex: `jeremiealcaraz`)
- Image: nom du repo app (ex: `inspiration`)

Format canonique:

`<registry>/<owner>/<app>:<version>@<digest>`

Exemple:

`host.tailnet.example/jeremiealcaraz/inspiration:v1.4.2@sha256:...`

## Convention de tag

- Releases prod: `vMAJOR.MINOR.PATCH` (SemVer)
- Optionnel non-prod: `rc-*`, `nightly-*` (jamais sur poppy prod)

## Convention digest

- Le digest est obligatoire pour la prod.
- Un tag seul est interdit en production.
- Le digest doit provenir du push CI (pas d'estimation locale).

---

## Flux release (golden path)

1. Créer un tag sur le repo app (ex: `v1.4.2`).
2. CI Gitea build + push l'image.
3. Récupérer le digest publié.
4. Ouvrir PR dans `infra`:
   - update `hosts/poppy/apps/<app>/release.conf` avec `tag + digest`.
5. Merger la PR.
6. L'auto-deploy `infra` exécute:
   - dry-run
   - apply
   - check
7. Vérifier app + logs.

## Flux rollback

1. Identifier digest N-1 connu bon.
2. Revenir au digest N-1 dans `release.conf`.
3. Merger la PR de rollback pour déclencher l'auto-deploy, ou redéployer manuellement via `just poppy-apply` si urgence.
4. Vérifier service et endpoint.

---

## Sécurité et credentials registry

- Credentials registry privée stockés dans `hosts/poppy/secrets/poppy.yaml` (SOPS).
- Déploiement credentials via `poppy-apply` (pas de login manuel persistant non tracé).
- Rotation token: mettre à jour SOPS puis `just poppy-apply`.

## Critères de conformité

Une app est conforme au standard si:

- elle est publiée depuis CI Gitea,
- `release.conf` contient `...:<tag>@sha256:...` et `compose.yml` utilise la variable image correspondante,
- `systemd` ne build pas au runtime,
- rollback digest documenté et testé.

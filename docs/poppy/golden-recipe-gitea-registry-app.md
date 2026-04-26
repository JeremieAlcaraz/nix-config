# Golden recipe — App Poppy via Gitea Registry image pinée

## Objectif

Cette recette est faite pour qu'un agent AI puisse migrer ou créer une app Poppy sans improviser.

Contrat final attendu:

```text
repo app Gitea
  -> tag release vX.Y.Z
  -> Gitea Actions build/push image
  -> PR automatique dans nix-config sur hosts/poppy/apps/<app>/release.conf
  -> merge humain
  -> auto-deploy Poppy post-merge
```

Règles absolues:

- Ne pas builder en production sur `poppy`.
- Ne pas déployer `latest`.
- Ne pas faire de `git pull` applicatif sur `poppy`.
- Toujours déployer une image immutable: `<registry>/<owner>/<app>:<tag>@sha256:<digest>`.
- Code applicatif dans le repo app; infra/runtime dans `nix-config`.
- Utiliser `Containerfile`, pas `Dockerfile`, sauf contrainte explicite.

---

## Secrets Gitea Actions

Les secrets suivants sont configurés au **niveau user Gitea** dans:

```text
https://host.tailnet.example/user/settings/actions/secrets
```

Ils sont donc disponibles pour les repos de l'utilisateur et ne doivent normalement pas être recréés repo par repo.

Secrets attendus pour les repos app:

- `REGISTRY_HOST`
- `REGISTRY_USERNAME`
- `REGISTRY_PASSWORD`
- `NIX_CONFIG_USERNAME`
- `NIX_CONFIG_TOKEN`
- `NIX_CONFIG_BASE_BRANCH` optionnel, défaut `main`

Secrets attendus pour `nix-config` auto-deploy:

- `POPPY_SSH_KEY_B64` recommandé
- `SOPS_AGE_KEY`
- `POPPY_SSH_KNOWN_HOSTS` optionnel

Ne jamais écrire ces secrets dans le repo.

---

## Pré-requis app

Pour une app nommée `<app>`:

- Repo app local: `~/code/<app>`
- Repo Gitea: `https://host.tailnet.example/jeremiealcaraz/<app>`
- Infra Poppy: `~/code/nix-config/hosts/poppy/apps/<app>`

Le registry canonique est:

```text
host.tailnet.example/jeremiealcaraz/<app>
```

---

## Étape 1 — Préparer le repo app

Dans `~/code/<app>`:

1. Ajouter un `Containerfile`.
2. Ajouter `.dockerignore`.
3. Ajouter un endpoint health si possible (`/health`, `/api/health`, etc.).
4. Ajouter un `justfile` avec une commande `deploy` qui crée/pousse un tag.

Exemple minimal `justfile`:

```just
set shell := ["bash", "-euo", "pipefail", "-c"]

deploy:
    @tag="$$(gum input --placeholder 'v0.1.0' --prompt 'Release tag: ')"; \
      test -n "$$tag"; \
      git diff --quiet; \
      git diff --cached --quiet; \
      git tag "$$tag"; \
      git push origin "$$tag"
```

Si `gum` n'est pas disponible, utiliser un `read -rp` classique.

---

## Étape 2 — Ajouter le workflow release dans le repo app

Créer:

```text
.gitea/workflows/release-image.yml
```

Le workflow doit faire exactement ces opérations:

1. Trigger sur tags `v*`.
2. Checkout manuel via Gitea local:
   - `http://host.containers.internal:3000/<owner>/<repo>.git`
3. Vérifier `Containerfile`.
4. Login registry Gitea via secrets user-level.
5. Build/push avec `docker buildx build --file Containerfile --push --provenance=false --metadata-file build-metadata.json`.
6. Extraire le digest depuis `build-metadata.json`.
7. Construire la ref immutable:
   - `host.tailnet.example/<owner>/<app>:<tag>@sha256:<digest>`
8. Cloner `nix-config`.
9. Mettre à jour uniquement:
   - `hosts/poppy/apps/<app>/release.conf`
10. Ouvrir une PR Gitea vers `nix-config`.

Points importants:

- Forcer le registry public HTTPS si le contexte contient `dandelion`, `:3000` ou `host.containers.internal`:

```bash
REGISTRY_HOST="host.tailnet.example"
```

- Ne pas utiliser `latest`.
- Le digest doit venir du build/push CI, pas d'un build local.

Pour créer un workflow, copier celui de référence et remplacer les occurrences app-spécifiques:

```text
~/code/prompt-lib-img/.gitea/workflows/release-image.yml
```

À remplacer:

- nom de l'app dans les messages,
- éventuels fichiers de preflight (`server/prod.ts` par exemple),
- `BRANCH_NAME`,
- `TARGET_FILE`,
- variable image (`PROMPT_LIB_IMG_IMAGE`, `MOODBOARD_IMAGE`, etc.),
- titre/body de PR.

---

## Étape 3 — Préparer l'infra dans nix-config

Créer ou nettoyer:

```text
hosts/poppy/apps/<app>/
├── .env.template
├── compose.yml
└── release.conf
```

### `release.conf`

Exemple:

```env
# <App> immutable image reference (non-secret)
# Format: <registry>/<owner>/<image>:<tag>@sha256:<digest>
APP_IMAGE=host.tailnet.example/jeremiealcaraz/<app>:v0.1.0@sha256:<digest>
```

La variable doit être spécifique et lisible:

- Moodboard: `MOODBOARD_IMAGE`
- Prompt-lib-img: `PROMPT_LIB_IMG_IMAGE`
- Nouvelle app: `<APP_UPPER_SNAKE>_IMAGE`

### `.env.template`

Inclure la variable image:

```env
APP_IMAGE={{APP_IMAGE}}
```

Ajouter les autres variables runtime, avec secrets sous forme de placeholders `{{SECRET_NAME}}` si nécessaire.

### `compose.yml`

Le service doit utiliser `image`, pas `build`:

```yaml
services:
  app:
    image: ${APP_IMAGE:?Set APP_IMAGE in .env}
    restart: unless-stopped
```

Interdit en prod:

```yaml
build: .
image: latest
```

---

## Étape 4 — Intégrer les scripts Poppy

Modifier dans `nix-config`:

```text
scripts/poppy/apply-from-magnolia.sh
hosts/poppy/bootstrap/apply-remote.sh
scripts/poppy/check.sh
```

Objectif:

1. `apply-from-magnolia.sh`
   - lire `hosts/poppy/apps/<app>/release.conf`,
   - injecter la variable image dans `.env`,
   - copier `compose.yml` + `.env` + fichiers nécessaires vers le staging.

2. `apply-remote.sh`
   - installer les fichiers depuis `/var/lib/poppy-deploy/`,
   - gérer les anciens fichiers legacy si migration depuis build local,
   - protéger les fichiers (`chmod 444`, `chattr +i`) selon conventions existantes,
   - redémarrer le service si nécessaire.

3. `check.sh`
   - vérifier service systemd enabled/active,
   - vérifier container running,
   - vérifier endpoint health si disponible,
   - vérifier drift des fichiers installés.

Si l'app a des données persistantes:

- ajouter/valider volumes,
- ajouter backup restic,
- faire un backup avant migration ou cleanup.

---

## Étape 5 — Service systemd

Créer ou adapter:

```text
hosts/poppy/systemd/<app>.service
```

Le démarrage doit tirer l'image pinée puis recréer le container:

```ini
ExecStart=/usr/bin/bash -lc '/usr/local/bin/podman-compose -f compose.yml pull && /usr/local/bin/podman-compose -f compose.yml up -d --force-recreate'
```

Ne pas utiliser:

```ini
podman-compose up --build
```

---

## Étape 6 — Premier déploiement manuel contrôlé

Avant toute migration risquée:

1. Faire un backup si données persistantes.
2. Depuis `nix-config`:

```bash
just poppy-dry-run
just poppy-apply
just poppy-check
```

3. Vérifier sur Poppy:

```bash
ssh poppy 'systemctl is-active <app>.service'
ssh poppy 'podman inspect <container> --format "{{.ImageName}}"'
ssh poppy 'curl -fsS http://127.0.0.1:<port>/<health-path>'
```

L'image inspectée doit être une ref digestée:

```text
host.tailnet.example/jeremiealcaraz/<app>@sha256:<digest>
```

---

## Étape 7 — Flow release normal

Depuis le repo app:

```bash
just deploy
```

Puis:

1. Vérifier que le workflow `release-image` réussit.
2. Vérifier qu'une PR est créée dans `nix-config`.
3. Relire la PR: elle doit modifier seulement `hosts/poppy/apps/<app>/release.conf`.
4. Merger la PR.
5. Le workflow `nix-config` se déclenche automatiquement:

```text
.gitea/workflows/poppy-auto-deploy-release.yml
```

Ce workflow détecte:

```text
hosts/poppy/apps/*/release.conf
```

Puis exécute:

```text
dry-run -> apply -> check
```

Aucun changement n'est nécessaire dans ce workflow pour une nouvelle app si elle respecte le chemin `hosts/poppy/apps/<app>/release.conf`.

---

## Étape 8 — Rollback

Rollback = revenir à une ancienne ref immutable dans `release.conf`.

Méthode recommandée:

1. Créer une PR dans `nix-config` qui remet l'ancienne ligne:

```env
APP_IMAGE=host.tailnet.example/jeremiealcaraz/<app>:vN-1@sha256:<old_digest>
```

2. Merger.
3. L'auto-deploy applique le rollback.
4. Vérifier service + endpoint.

Ne jamais rollback en taguant `latest` ou en repoussant un tag existant.

---

## Checklist agent AI

### Repo app

- [ ] Repo Gitea existe.
- [ ] `Containerfile` présent.
- [ ] `.dockerignore` présent.
- [ ] `just deploy` crée/pousse un tag SemVer `vX.Y.Z`.
- [ ] `.gitea/workflows/release-image.yml` présent.
- [ ] Workflow utilise secrets user-level, sans les redéfinir repo par repo.
- [ ] Workflow pousse vers `host.tailnet.example`.
- [ ] Workflow extrait un digest depuis `build-metadata.json`.
- [ ] Workflow ouvre une PR `nix-config` sur `release.conf` uniquement.

### nix-config

- [ ] `hosts/poppy/apps/<app>/release.conf` présent.
- [ ] `release.conf` contient `<APP>_IMAGE=<tag>@sha256:<digest>`.
- [ ] `.env.template` contient `{{<APP>_IMAGE}}`.
- [ ] `compose.yml` utilise `image: ${<APP>_IMAGE:?Set ...}`.
- [ ] Aucun `build:` dans le compose prod.
- [ ] Service systemd fait `pull && up -d --force-recreate`.
- [ ] Scripts `apply-from-magnolia.sh`, `apply-remote.sh`, `check.sh` intégrés.
- [ ] Backup prévu si données persistantes.
- [ ] `just poppy-dry-run`, `just poppy-apply`, `just poppy-check` OK.

### Validation finale

- [ ] `just deploy` dans repo app OK.
- [ ] Workflow app OK.
- [ ] PR `nix-config` créée automatiquement.
- [ ] PR mergée.
- [ ] Workflow auto-deploy `nix-config` OK.
- [ ] `systemctl is-active <app>.service` OK.
- [ ] `podman inspect` montre le digest attendu.
- [ ] endpoint health OK.

---

## Exemples validés

Apps déjà validées avec ce modèle:

- `moodboard`
- `prompt-lib-img`

Run auto-deploy validé:

- `prompt-lib-img` v0.1.1 via PR `nix-config` #137
- workflow `poppy-auto-deploy-release.yml` run `1381` terminé en succès

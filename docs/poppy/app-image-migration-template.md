# Template — Migration déclarative d'une app Poppy vers image Gitea immuable

## Objectif

Ce template sert à migrer une app Poppy vers le modèle cible reproductible:

```text
repo app Gitea
  -> tag release SemVer
  -> CI Gitea build/push image
  -> infra référence une image tag+digest dans release.conf
  -> poppy-apply installe compose/env/systemd déclaratifs
  -> runtime Poppy fait pull + up, sans build local
```

Le but n'est pas seulement de changer une image conteneur: il s'agit de rendre la frontière **app / infra / runtime** explicite, déclarative et testable.

Références:

- [Golden recipe — App Poppy via Gitea Registry image pinée](./golden-recipe-gitea-registry-app.md)
- [Stratégie registry images immuables](./registry-strategy.md)
- [Auto-déploiement Poppy sur release.conf](./auto-deploy-release-conf.md)

## Variables à renseigner

| Variable | Exemple | Notes |
| --- | --- | --- |
| `<app>` | `twenty` | Nom canonique runtime et répertoire `hosts/poppy/apps/<app>` |
| `<repo_app>` | `jeremiealcaraz/twenty` | Repo Gitea qui contient le code applicatif |
| `<image_var>` | `TWENTY_IMAGE` | Variable dans `release.conf` et `.env.template` |
| `<port>` | `3000` | Port public local exposé par Poppy |
| `<health_path>` | `/healthz` | Endpoint smoke test si disponible |
| `<data_paths>` | `/root/apps/<app>/data` | Chemins persistants à sauvegarder avant cutover |
| `<systemd_unit>` | `<app>.service` | Unit déclarative installée sur Poppy |
| `<registry_ref>` | `host.tailnet.example/jeremiealcaraz/<app>:vX.Y.Z@sha256:<digest>` | Image prod immuable |

## Principes non négociables

- Le code applicatif vit dans le repo app, pas dans `infra`.
- `infra` reste la source de vérité runtime: `compose.yml`, `.env.template`, `release.conf`, systemd, backups, checks, runbooks.
- Poppy ne build pas en production.
- Poppy ne fait pas de `git pull` applicatif.
- La prod ne déploie jamais `latest` ni un tag seul.
- Toute image prod est référencée en `<tag>@sha256:<digest>`.
- Les secrets restent dans SOPS ou dans les secrets Gitea Actions, jamais en clair.
- Le cleanup legacy est une phase séparée, après observation et validation rollback.

## Scope par défaut

### Inclus

- Audit de l'app actuelle.
- Création ou validation du repo app Gitea.
- Ajout `Containerfile`, `.dockerignore`, workflow release image et commande de tag.
- Ajout `hosts/poppy/apps/<app>/release.conf`.
- Adaptation `compose.yml` pour utiliser `image: ${<image_var>}` au lieu de `build:` ou d'un tag mutable.
- Adaptation systemd pour `pull && up -d --force-recreate`.
- Intégration dans `scripts/poppy/apply-from-magnolia.sh`, `hosts/poppy/bootstrap/apply-remote.sh`, `scripts/poppy/check.sh`.
- Documentation du release flow, du rollback et des validations.

### Hors scope par défaut

- Migration fonctionnelle de l'application.
- Migration destructive de données.
- Suppression immédiate des anciens répertoires, buckets, repos Restic, images registry ou alias Tailscale.
- Changement d'orchestrateur.
- Rotation de secrets sans besoin explicite.

## Checklist de migration

### 1. Audit initial

- [ ] Identifier le runtime actuel: systemd unit, `WorkingDirectory`, compose file, containers, ports.
- [ ] Identifier la source applicative actuelle: repo, checkout local, build context éventuel.
- [ ] Identifier les données persistantes: volumes, DB, buckets Garage, repos Restic, uploads locaux.
- [ ] Identifier les secrets: SOPS, `.env`, secrets stockés en DB, credentials registry.
- [ ] Identifier les endpoints de validation: HTTP public, localhost, healthcheck, logs.
- [ ] Lister les artefacts legacy qui ne devront être supprimés qu'en cleanup.

Commandes utiles:

```bash
rg -n "<app>|<old_name>" hosts/poppy scripts docs ops _factory --glob '!secrets/**'
ssh poppy 'systemctl status <systemd_unit> --no-pager'
ssh poppy 'podman ps -a --format "{{.Names}} {{.Image}} {{.Status}}" | grep -E "<app>|<old_name>"'
```

### 2. Repo app et CI image

Dans `~/code/<app>`:

- [ ] Le repo Gitea `<repo_app>` existe.
- [ ] `Containerfile` existe et build l'image prod.
- [ ] `.dockerignore` limite le contexte de build.
- [ ] Le repo contient une commande de release, par exemple `just deploy`.
- [ ] `.gitea/workflows/release-image.yml` build et push sur tag `v*`.
- [ ] Le workflow utilise les secrets user-level Gitea: `REGISTRY_HOST`, `REGISTRY_USERNAME`, `REGISTRY_PASSWORD`, `NIX_CONFIG_USERNAME`, `NIX_CONFIG_TOKEN`.
- [ ] Le workflow force le registry canonique `host.tailnet.example`.
- [ ] Le workflow extrait le digest publié depuis le push CI.
- [ ] Le workflow ouvre une PR `infra` qui modifie seulement `hosts/poppy/apps/<app>/release.conf`.

Validation:

```bash
git tag vX.Y.Z && git push origin vX.Y.Z
# puis vérifier le package container dans Gitea et la PR infra créée
```

### 3. Infra déclarative app

Créer ou adapter:

```text
hosts/poppy/apps/<app>/
├── .env.template
├── compose.yml
└── release.conf
```

`release.conf`:

```env
# <App> immutable image reference (non-secret)
# Format: <registry>/<owner>/<image>:<tag>@sha256:<digest>
<image_var>=host.tailnet.example/jeremiealcaraz/<app>:vX.Y.Z@sha256:<digest>
```

`.env.template`:

```env
<image_var>={{<image_var>}}
# autres variables non secrètes ou placeholders SOPS: {{SECRET_NAME}}
```

`compose.yml`:

```yaml
services:
  <app>:
    image: ${<image_var>:?Set <image_var> in .env}
    restart: unless-stopped
    ports:
      - "<port>:<container_port>"
```

Interdits en prod:

```yaml
build: .
image: latest
image: <registry>/<owner>/<app>:vX.Y.Z   # sans digest
```

### 4. Intégration poppy-apply

Modifier uniquement ce qui est nécessaire pour `<app>`:

- `scripts/poppy/apply-from-magnolia.sh`
  - [ ] Lire `release.conf`.
  - [ ] Injecter `<image_var>` dans l'env généré.
  - [ ] Copier `compose.yml`, `.env` et fichiers runtime vers le staging.
  - [ ] Ne pas embarquer le code app dans `infra`.

- `hosts/poppy/bootstrap/apply-remote.sh`
  - [ ] Installer les fichiers staged vers `/root/apps/<app>`.
  - [ ] Installer ou mettre à jour `<systemd_unit>`.
  - [ ] Préserver les chemins data.
  - [ ] Redémarrer le service de façon idempotente.

- `scripts/poppy/check.sh`
  - [ ] Vérifier que `release.conf` contient `@sha256:`.
  - [ ] Vérifier que le compose installé n'a pas de `build:`.
  - [ ] Vérifier que le service est enabled/active.
  - [ ] Vérifier que le container attendu tourne.
  - [ ] Vérifier que l'image inspectée correspond au digest attendu.
  - [ ] Vérifier l'endpoint health si disponible.

### 5. Systemd

Créer ou adapter:

```text
hosts/poppy/systemd/<app>.service
```

Pattern attendu:

```ini
[Service]
Type=oneshot
RemainAfterExit=yes
WorkingDirectory=/root/apps/<app>
ExecStart=/usr/bin/bash -lc '/usr/local/bin/podman-compose -f /root/apps/<app>/compose.yml --env-file /root/apps/<app>/.env pull && /usr/local/bin/podman-compose -f /root/apps/<app>/compose.yml --env-file /root/apps/<app>/.env up -d --force-recreate'
ExecStop=/usr/local/bin/podman-compose -f /root/apps/<app>/compose.yml --env-file /root/apps/<app>/.env down
```

À supprimer si présent:

```ini
podman-compose up --build
```

### 6. Backup et rollback avant cutover

Avant le premier apply:

- [ ] Déclencher ou vérifier un backup Restic récent si données persistantes.
- [ ] Documenter le chemin restore.
- [ ] Identifier la dernière image connue bonne ou le dernier mode runtime legacy.
- [ ] Préparer le rollback digest: ancien `<image_var>=...@sha256:<old_digest>`.
- [ ] Ne pas supprimer les artefacts legacy avant une fenêtre d'observation.

Rollback normal:

```bash
# PR infra qui remet l'ancien digest dans release.conf
git revert <commit-bump-image>
# merge -> auto-deploy ou just poppy-apply en urgence contrôlée
```

Rollback d'urgence:

```bash
just poppy-dry-run
just poppy-apply
just poppy-check
```

### 7. Premier déploiement contrôlé

Depuis `infra`:

```bash
just poppy-dry-run
just poppy-apply
just poppy-check
```

Validations Poppy:

```bash
ssh poppy 'systemctl is-active <systemd_unit>'
ssh poppy 'podman inspect <container> --format "{{.ImageName}} {{.Image}}"'
ssh poppy 'curl -fsS http://127.0.0.1:<port><health_path>'
curl -fsS -I https://<app>host.tailnet.example/ | head -10
```

Critères d'acceptation:

- [ ] Service actif.
- [ ] Endpoint public sain.
- [ ] Container démarré depuis l'image digestée attendue.
- [ ] Aucun build runtime.
- [ ] `just poppy-check` passe.

### 8. Observation

Pendant la fenêtre d'observation:

- [ ] Surveiller logs systemd et applicatifs.
- [ ] Surveiller backups Restic et métriques si l'app a des données.
- [ ] Vérifier absence de drift entre fichiers repo et fichiers installés.
- [ ] Garder le rollback documenté et exécutable.

Exemples:

```bash
ssh poppy 'journalctl -u <systemd_unit> -n 100 --no-pager'
ssh poppy 'systemctl list-timers --all | grep -E "<app>|restic"'
```

### 9. Cleanup legacy séparé

Créer une issue dédiée si le cleanup est destructif.

Ne supprimer qu'après validation explicite:

- [ ] Ancien service systemd.
- [ ] Ancien répertoire runtime ou checkout app sur Poppy.
- [ ] Ancien container/image locale non utilisée.
- [ ] Ancien alias Tailscale.
- [ ] Ancien bucket/key Garage si renommage de bucket.
- [ ] Ancien repo Restic/GDrive si migration backup.
- [ ] Anciennes images registry si la décision est purge plutôt que rétention.
- [ ] Références docs/checks/monitoring obsolètes.

Chaque suppression doit avoir une validation inverse, par exemple:

```bash
ssh poppy '! systemctl list-unit-files <old_unit> --no-legend | grep -q .'
ssh poppy '! podman ps -a --format "{{.Names}}" | grep -qx "<old_container>"'
```

## Dry-run papier — exemple Twenty

Twenty illustre une app candidate plus complexe qu'Imagia:

- `hosts/poppy/apps/twenty/compose.yml` utilise déjà une image upstream versionnée (`twentycrm/twenty:${TAG:-v1.18.1}`), mais pas une image Gitea interne pinée par digest.
- `hosts/poppy/systemd/twenty.service` fait `up -d` sans `pull && up -d --force-recreate`.
- Une migration conforme demanderait au minimum:
  - choisir si l'image canonique reste upstream digestée ou devient une image miroir Gitea interne;
  - ajouter `hosts/poppy/apps/twenty/release.conf` avec `TWENTY_IMAGE=...@sha256:...`;
  - remplacer les deux services `server` et `worker` par `${TWENTY_IMAGE}`;
  - adapter `apply-from-magnolia.sh`, `apply-remote.sh` et `check.sh`;
  - vérifier backups Restic et Garage S3 avant cutover.

Ce dry-run confirme que le template couvre aussi les apps multi-services et pas seulement les apps mono-container comme Imagia.

## Definition of done pour une migration issue de ce template

- [ ] App repo et infra repo ont des responsabilités séparées.
- [ ] Image publiée par CI ou source digestée explicitement décidée.
- [ ] `release.conf` contient la référence immutable.
- [ ] `compose.yml` consomme la référence immutable.
- [ ] systemd ne build pas et fait `pull && up -d --force-recreate`.
- [ ] `poppy-apply` déploie tout déclarativement.
- [ ] `poppy-check` détecte les régressions clés.
- [ ] Backup/restore et rollback sont documentés.
- [ ] Cleanup legacy traité dans une issue séparée si destructif.

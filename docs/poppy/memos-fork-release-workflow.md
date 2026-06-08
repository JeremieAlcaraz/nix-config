# Workflow Memos — fork, image Gitea Registry, déploiement Poppy et rollback

## Objectif

Ce document décrit le flux reproductible pour maintenir le fork Memos personnel, publier une image container OCI dans Gitea Registry, puis faire consommer cette image par Poppy via le pattern immutable `tag@sha256`.

Le principe de sécurité est simple:

```text
image container = application/runtime Memos
volume Poppy + S3/Garage = données Memos
```

Changer l'image ne doit pas supprimer ni recréer:

- `/root/apps/memos/data`;
- `/root/apps/memos/data/memos_prod.db`;
- le bucket Garage/S3 Memos;
- les pièces jointes existantes;
- les secrets.

---

## Chemins de référence

Repo app local:

```text
~/code/memos
```

Repo infra local:

```text
~/code/infra
```

Fichier infra qui choisit l'image Memos en production:

```text
hosts/poppy/apps/memos/release.conf
```

Image actuellement déployée après la migration vers le fork:

```text
host.tailnet.example/jeremiealcaraz/memos:v0.29.1-jja.5@sha256:8c5cbdc2e3d71013701bc897620820268d7d6b0fcefef4a824bc2f6598eed259
```

Rollback connu:

```text
neosmemo/memos:stable@sha256:3e1253477066eb2aefa91145f7f9038bb931ed88c8a3ee05310a933594cdba7d
```

---

## 1. Vérifier le fork local

```bash
cd ~/code/memos
git status --short --branch
git remote -v
```

Attendu:

```text
origin    gitea@host.tailnet.example:jeremiealcaraz/memos.git
upstream  https://github.com/usememos/memos.git
upstream push: DISABLED
```

---

## 2. Synchroniser depuis upstream

Commande recommandée:

```bash
cd ~/code/memos
just sync-upstream
```

Ce helper:

1. exige un worktree clean sur `main`;
2. fetch `upstream/main`;
3. fast-forward si possible;
4. crée une branche `sync/upstream-YYYYmmdd-HHMMSS` si le fork a divergé;
5. tente un merge;
6. lance `pi --mode rpc` en cas de conflit pour aider à proposer une résolution.

Sans assistant Pi automatique:

```bash
cd ~/code/memos
just sync-upstream-no-pi
```

Après sync réussie:

```bash
git status --short --branch
git log --oneline --decorate -5
git push origin main
```

---

## 3. Publier une image Memos dans Gitea Registry

Choisir un tag fork-spécifique:

```text
vX.Y.Z-jja.N
```

Exemple:

```bash
cd ~/code/memos
just image-ref v0.29.1-jja.6
just release-image-tag v0.29.1-jja.6
```

Le tag déclenche:

```text
.gitea/workflows/release-image.yml
```

Le workflow:

- build les assets frontend;
- build l'image OCI avec Buildah;
- push vers Gitea Registry;
- inspecte le digest avec Skopeo;
- affiche l'image immutable `tag@sha256:<digest>` dans les logs et le résumé du job.

Le registry cible est:

```text
host.tailnet.example/jeremiealcaraz/memos:<tag>
```

---

## 4. Récupérer et vérifier le digest

Dans Gitea Actions, relever la ligne:

```text
Immutable reference: host.tailnet.example/jeremiealcaraz/memos:<tag>@sha256:<digest>
```

Vérifier le manifest sans lancer l'image:

```bash
TOKEN='<token Gitea avec accès registry>'
TAG='v0.29.1-jja.6'
DIGEST='sha256:<digest>'

curl -fsSI -u "jeremiealcaraz:${TOKEN}" \
  -H 'Accept: application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json' \
  "https://host.tailnet.example/v2/jeremiealcaraz/memos/manifests/${TAG}" \
  | tr -d '\r' \
  | grep -i "docker-content-digest: ${DIGEST}"
```

Vérifier que Poppy peut pull l'image avec Podman, sans redémarrer Memos:

```bash
IMAGE='host.tailnet.example/jeremiealcaraz/memos:<tag>@sha256:<digest>'
TOKEN='<token Gitea avec accès registry>'

printf '%s' "$TOKEN" | ssh poppy 'set -euo pipefail
AUTHFILE="$(mktemp)"
rm -f "$AUTHFILE"
trap "rm -f $AUTHFILE" EXIT
TOKEN="$(cat)"
printf "%s" "$TOKEN" | podman login host.tailnet.example \
  --username jeremiealcaraz \
  --password-stdin \
  --authfile "$AUTHFILE" >/dev/null
podman pull --authfile "$AUTHFILE" "'"$IMAGE"'"
echo "[OK] image pullable from Poppy"
'
```

---

## 5. Basculer Poppy vers une nouvelle image

Dans `~/code/infra`, modifier uniquement:

```text
hosts/poppy/apps/memos/release.conf
```

Exemple:

```env
# Memos immutable image reference (non-secret)
# Format: <registry>/<owner>/<image>:<tag>@sha256:<digest>
# Personal fork image published from ~/code/memos via Gitea Actions.
# Source tag: v0.29.1-jja.6
# Rollback: neosmemo/memos:stable@sha256:3e1253477066eb2aefa91145f7f9038bb931ed88c8a3ee05310a933594cdba7d
MEMOS_IMAGE=host.tailnet.example/jeremiealcaraz/memos:v0.29.1-jja.6@sha256:<digest>
```

Ne pas modifier pour une simple bascule image:

- `hosts/poppy/apps/memos/compose.yml`;
- `hosts/poppy/systemd/memos.service`;
- les volumes;
- les secrets;
- les scripts Garage/S3.

Déployer:

```bash
cd ~/code/infra
just poppy-dry-run
just poppy-apply
just poppy-check
```

---

## 6. Validations post-déploiement

Vérifier l'image runtime:

```bash
ssh poppy "podman inspect memos --format '{{.ImageName}} {{.Image}}'"
```

Vérifier la version Memos:

```bash
ssh poppy 'podman exec memos /usr/local/memos/memos version'
```

Vérifier HTTP public:

```bash
curl -fsSI https://host.tailnet.example/ | head
```

Vérifier que le stockage reste S3:

```bash
ssh poppy "sqlite3 /root/apps/memos/data/memos_prod.db \"SELECT json_extract(value,'$.storageType'), json_extract(value,'$.s3Config.endpoint') FROM system_setting WHERE name='STORAGE';\""
```

Attendu:

```text
S3|https://host.tailnet.example
```

Vérifier le check global:

```bash
just poppy-check
```

Points attendus importants:

```text
[OK] memos running image digest matches release.conf
[OK] memos storage type: S3
[OK] memos S3 endpoint: https://host.tailnet.example
[OK] drift /root/apps/memos/.env
[OK] drift /root/apps/memos/compose.yml
```

---

## 7. Rollback

Le rollback consiste à remettre l'ancien digest dans:

```text
hosts/poppy/apps/memos/release.conf
```

Exemple rollback vers l'image upstream connue:

```env
MEMOS_IMAGE=neosmemo/memos:stable@sha256:3e1253477066eb2aefa91145f7f9038bb931ed88c8a3ee05310a933594cdba7d
```

Puis redéployer:

```bash
cd ~/code/infra
just poppy-dry-run
just poppy-apply
just poppy-check
```

Vérifier:

```bash
ssh poppy "podman inspect memos --format '{{.ImageName}} {{.Image}}'"
curl -fsSI https://host.tailnet.example/ | head
```

Le rollback ne doit pas toucher aux données, car le volume reste:

```yaml
./data:/var/opt/memos
```

---

## 8. Règles de prudence

- Ne jamais déployer `latest`.
- Toujours utiliser `tag@sha256:<digest>`.
- Ne jamais builder sur Poppy.
- Ne pas supprimer `/root/apps/memos/data`.
- Ne pas recréer le bucket Garage/S3 pour une simple bascule image.
- Garder un digest rollback dans `release.conf` tant que la nouvelle image n'a pas plusieurs jours de recul.
- Si un changement fonctionnel Memos est introduit, publier une nouvelle image et garder l'ancien digest prêt pour rollback.

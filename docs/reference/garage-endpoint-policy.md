# Politique des endpoints Garage

Cette policy est la source de vérité pour choisir une URL Garage. Elle sépare explicitement l'API S3 authentifiée, les endpoints website accessibles dans le tailnet et les origines destinées à Internet.

## Règle de décision

| Besoin | Endpoint à utiliser |
| --- | --- |
| Lire, écrire, lister ou supprimer des objets avec un client S3 | `https://host.tailnet.example` avec des credentials dédiés |
| Lire directement un objet J12Z depuis le tailnet sans credential S3 | `https://host.tailnet.example/<object-key>` |
| Publier un média J12Z sur Internet | `https://assets.jeremiealcaraz.com/<object-key>` |
| Lire directement un objet Brand depuis le tailnet sans credential S3 | `https://host.tailnet.example/<object-key>` |
| Publier un média Brand sur Internet | `https://brand.jeremiealcaraz.com/images/<id>.<format>` pour les copies publiées explicitement depuis MimiBrand |

L'appartenance au tailnet constitue l'authentification réseau des endpoints `*host.tailnet.example`. Les endpoints website ne demandent ensuite aucune clé S3 pour lire les objets autorisés.

## Matrice canonique

| Endpoint | Exposition | Interface | Authentification | Rôle canonique | Consommateurs autorisés | Usages interdits |
| --- | --- | --- | --- | --- | --- | --- |
| `https://host.tailnet.example` | Tailnet | Garage S3 API, port `3900` | Tailscale puis access key/secret key S3 | Endpoint commun pour les opérations objet authentifiées | Applications, scripts, jobs, backups, restores et clients S3 | URL d'image publique, lecture website anonyme, sélection de bucket par hostname |
| `https://host.tailnet.example` | Tailnet | Garage website, port `3902` | Tailscale uniquement pour les lectures | URL de lecture interne du bucket `j12z-assets` et sélecteur `Host` utilisé derrière l'origine publique | Prévisualisation, diagnostic interne et proxy Hawthorn | Exports publics, HTML public ou opérations S3 |
| `https://assets.jeremiealcaraz.com` | Internet public | Garage website via Cloudflare Tunnel et Hawthorn | Aucune pour `GET`/`HEAD` | Origine publique canonique des médias éditoriaux J12Z | `j12zcontent`, `j12zdotcom` et consommateurs publics J12Z | Upload, administration Garage, assets Brand ou stockage générique multi-produit |
| `https://host.tailnet.example` | Tailnet | Garage website, port `3902` | Tailscale uniquement pour les lectures | URL de lecture interne canonique du bucket `brand` | Humains et outillage Brand dans le tailnet | HTML Internet public, opérations S3 ou médias J12Z |
| `https://brand.jeremiealcaraz.com` | Internet public | Garage website via Cloudflare Tunnel et Hawthorn | Aucune pour `GET`/`HEAD` | Copies raster publiées explicitement, bucket `mimibrand-public` | Destinataires des liens publics MimiBrand | Application, originaux privés, écriture ou administration |

## Pourquoi deux endpoints J12Z ?

Les deux URLs suivantes lisent les mêmes objets :

```text
https://host.tailnet.example/blog/<slug>/cover.webp
https://assets.jeremiealcaraz.com/blog/<slug>/cover.webp
```

Le premier endpoint est la vue interne native de Garage. Garage sélectionne le bucket `j12z-assets` depuis le header `Host`.

Le second endpoint est l'origine Internet. Cloudflare rejoint Hawthorn, puis Caddy transmet la requête à `lotus:3902` avec :

```text
Host: host.tailnet.example
```

Le hostname interne reste donc nécessaire comme sélecteur technique, mais les producteurs de contenu public doivent écrire uniquement `assets.jeremiealcaraz.com`.

## Décision de scalabilité

Conserver un hostname website tailnet par bucket :

```text
<produit>host.tailnet.example/<object-key>
```

Cette convention correspond au routage natif de Garage, qui sélectionne le bucket par hostname. Elle isole les domaines de panne, de cache et de sécurité et ne nécessite aucun routeur central.

Ne pas créer :

```text
host.tailnet.example/<bucket>/<object-key>
```

Cette forme nécessiterait un proxy central avec réécriture de chemin et table de routage. Elle ajoute un domaine de panne commun sans besoin de scale actuellement démontré.

Lorsqu'un produit nécessite une diffusion Internet, lui attribuer une origine publique possédée par le produit et la publier avec le golden path `cloudflare-publish-service`. Ne jamais rendre une URL MagicDNS/Tailscale canonique dans du contenu destiné à Internet.

## Policy par endpoint

### API S3 authentifiée

- Propriétaire : Garage sur `lotus`.
- Service Tailscale : `svc:s3 -> root@lotus:3900`.
- Requête racine anonyme attendue : HTTP `403` avec TLS valide.
- Méthodes : selon les permissions de la clé S3 et du bucket.
- Cache : responsabilité du client ; ne pas appliquer la policy CDN des assets publics.
- Retrait : seulement après migration de tous les clients S3 vers un successeur explicitement documenté.

Smoke :

```bash
curl -sS -o /dev/null \
  -w 'http=%{http_code} verify=%{ssl_verify_result}\n' \
  https://host.tailnet.example/
```

### Website J12Z dans le tailnet

- Propriétaire : Garage sur `lotus`.
- Service Tailscale : `svc:j12z-assets -> root@lotus:3902`.
- Bucket sélectionné : `j12z-assets` via le hostname.
- Méthodes attendues : `GET` et `HEAD`.
- Cache : comportement Garage website ; cet endpoint n'est pas le contrat CDN public.
- Retrait : interdit tant que Hawthorn l'utilise comme header `Host` ou qu'un consommateur interne déclaré en dépend.

Smoke :

```bash
curl -fsSI \
  https://host.tailnet.example/blog/love-coins/cover.webp
```

### Origine publique J12Z

- Propriétaire : Hawthorn et le tunnel Cloudflare local `j12z-assets`.
- Upstream : `lotus:3902` avec `Host: host.tailnet.example`.
- Méthodes autorisées : `GET` et `HEAD`; les autres reçoivent HTTP `405`.
- Cache succès : Caddy déclare `public, max-age=300, stale-while-revalidate=86400`; la couche Cloudflare peut publier un TTL effectif différent et doit toujours conserver une policy `public` explicite.
- Cache observé le 2026-07-20 sur un MISS Cloudflare : `public, max-age=14400, stale-while-revalidate=86400`.
- Cache objet absent : `no-store`.
- Retrait : exige une migration complète de tous les producteurs et consommateurs J12Z.

Smoke :

```bash
./hosts/hawthorn/scripts/check-public-assets.sh
```

### Website Brand dans le tailnet

- Propriétaire : Garage sur `lotus`.
- Service Tailscale : `svc:brand-assets -> root@lotus:3902`.
- Bucket sélectionné : `brand` grâce à l'alias Garage `brand-assets`.
- Méthodes attendues : `GET` et `HEAD`.
- Cache : comportement Garage website.
- Usage actuel : lecture et diagnostic internes. L'application Brand sert les images via ses routes `/api/storage/*` et crée ses liens signés via l'API S3 tailnet.
- Origine Internet séparée : seules les copies du bucket `mimibrand-public` sont servies par `brand.jeremiealcaraz.com`, avec `Cache-Control: no-store`. Voir le [runbook MimiBrand](../../hosts/hawthorn/services/public-gateway/mimibrand.md).
- Retrait : seulement après audit des références et remplacement de tous les consommateurs internes.

Smoke :

```bash
curl -fsSI \
  https://host.tailnet.example/_thumbs/demo-assets/assets/cat-banner.png.webp
```

## Garde-fous

- Ajouter tout nouveau service Garage `3900`/`3902` à cette policy dans le même changement.
- Attribuer exactement un rôle canonique à chaque endpoint.
- Ne jamais appeler un endpoint MagicDNS/Tailscale « public » sans préciser « public dans le tailnet ».
- Ne jamais utiliser l'endpoint website pour écrire ou administrer des objets.
- Ne jamais utiliser l'endpoint S3 comme URL canonique de média Internet.
- Ne jamais publier de hostname `*host.tailnet.example` dans un export public.
- Conserver les credentials uniquement dans SOPS ou le secret provider propriétaire du workload.
- Vérifier cette policy avec :

```bash
python3 scripts/garage/check-endpoint-policy.py
```

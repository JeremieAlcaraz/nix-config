# Hawthorn

Gateway centralisé pour les services web publics. Hawthorn exécute Caddy derrière Cloudflare Tunnel et reste le point d'entrée de `jeremiealcaraz.com`.

## Origine canonique des médias J12Z

Les images éditoriales vivent dans le bucket Garage `j12z-assets`, servi depuis le CT Lotus sur le port website `3902`.

Origine publique canonique :

```text
https://assets.jeremiealcaraz.com/<object-key>
```

Flux :

```text
assets.jeremiealcaraz.com
  -> tunnel Cloudflare local j12z-assets (aa22a1a7-dc06-4177-a079-ada855e25c6b)
  -> cloudflared-assets sur Hawthorn
  -> Caddy virtual host assets.jeremiealcaraz.com
  -> http://lotus:3902/<object-key>
     Host: host.tailnet.example
```

Garage sélectionne le bucket website depuis le hostname. Hawthorn conserve donc le header `Host` de l'alias Garage tout en diffusant les médias sur un domaine public dédié.

## Tunnel dédié et reproductibilité

Le tunnel `j12z-assets` est un tunnel Cloudflare **localement géré**, distinct du tunnel distant `j12z-production` utilisé par le site principal.

Cette séparation permet de versionner dans Git :

- le service systemd `cloudflared-assets` ;
- l'origine locale et le Host header ;
- l'identifiant stable du tunnel ;
- la route Caddy ;
- les checks publics.

Les credentials JSON du tunnel sont chiffrés dans :

```text
hosts/hawthorn/secrets/hawthorn.yaml
```

Ils sont installés en lecture seule par sops-nix. Le certificat d'administration `~/.cloudflared/cert.pem` reste uniquement sur le contrôleur et sert à gérer la route DNS ; il n'est pas copié sur Hawthorn.

Dry-run puis application DNS :

```bash
./hosts/hawthorn/scripts/ensure-assets-origin.sh
./hosts/hawthorn/scripts/ensure-assets-origin.sh apply
```

Le script vérifie l'identité du tunnel avant toute mutation et utilise `cloudflared tunnel route dns --overwrite-dns` uniquement pour `assets.jeremiealcaraz.com`.

## Route temporaire `/media`

La route suivante reste disponible pendant la migration des exports et du site :

```text
https://jeremiealcaraz.com/media/<object-key>
```

Elle ne constitue plus l'origine canonique. Elle sera retirée après :

1. migration de `j12zcontent` (#74) ;
2. synchronisation et déploiement de `j12zdotcom` (#1207) ;
3. vérification qu'aucun export public ou code applicatif ne référence `/media` comme base média.

L'endpoint Tailscale suivant reste un alias interne de compatibilité :

```text
https://host.tailnet.example/<object-key>
```

Il ne doit jamais être utilisé dans des exports destinés au web public.

## Cache et méthodes

Seules les méthodes `GET` et `HEAD` sont acceptées. Les autres reçoivent HTTP 405.

Les réponses réussies utilisent :

```text
Cache-Control: public, max-age=300, stale-while-revalidate=86400
```

Les clés éditoriales peuvent rester stables lorsqu'une cover est remplacée : elles ne sont donc pas marquées `immutable`. Les réponses 404 utilisent `Cache-Control: no-store`.

## Vérifications

Smoke public complet :

```bash
./hosts/hawthorn/scripts/check-public-assets.sh
```

Le check :

1. interroge explicitement le DNS-over-HTTPS public Cloudflare ;
2. exige HTTP 200 pour `HEAD` et `GET` ;
3. vérifie `Content-Type: image/webp` ;
4. vérifie la signature RIFF/WebP et un corps non vide ;
5. vérifie la présence d'une politique de cache publique.

Vérification locale du virtual host depuis Hawthorn :

```bash
curl -fsSI \
  -H 'Host: assets.jeremiealcaraz.com' \
  http://127.0.0.1/blog/productivite-douce/cover.webp
```

## Déploiement

Respecter le workflow cache-first du dépôt :

1. commit et push sur `main` ;
2. build de `nixosConfigurations.hawthorn` sur Magnolia ;
3. switch sur Hawthorn depuis son checkout `/etc/nixos`, en substituant depuis le cache Magnolia ;
4. vérifier `caddy` et `cloudflared-assets` ;
5. appliquer la route DNS depuis le contrôleur ;
6. exécuter le smoke public et le workflow Gitea.

Ne pas builder Hawthorn depuis Marigold.

## Rollback

1. Supprimer le CNAME avec `cloudflared tunnel route dns` ou via l'API Cloudflare contrôlée.
2. Revenir au commit Hawthorn précédent et redéployer avec le workflow cache-first.
3. La route temporaire `/media` continue de servir les médias pendant le rollback.
4. Conserver `svc:j12z-assets -> lotus:3902` : il n'est pas modifié par le tunnel public.

Le rollback ne touche ni les objets Garage, ni les clés d'objet, ni les backups.

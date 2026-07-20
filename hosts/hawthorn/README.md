# Hawthorn

Gateway centralisé pour les services web publics. Hawthorn exécute Caddy derrière un tunnel Cloudflare et reste le point d'entrée de `jeremiealcaraz.com`.

## Origine publique des médias J12Z

Les images éditoriales vivent dans le bucket Garage `j12z-assets`, servi depuis le CT Lotus sur le port website `3902`.

Flux public :

```text
https://jeremiealcaraz.com/media/<object-key>
  -> Cloudflare (DNS, TLS et proxy)
  -> tunnel Hawthorn
  -> Caddy handle_path /media/*
  -> http://lotus:3902/<object-key>
     Host: host.tailnet.example
```

`handle_path` retire le préfixe `/media` avant le proxy. Ainsi :

```text
https://jeremiealcaraz.com/media/blog/productivite-douce/cover.webp
```

sert l'objet Garage canonique :

```text
blog/productivite-douce/cover.webp
```

Garage sélectionne le bucket website depuis le hostname. Hawthorn conserve donc le header `Host` de l'alias Garage tout en diffusant les médias sur l'origine publique existante du site.

L'endpoint suivant reste un alias de compatibilité interne pendant la migration des consommateurs :

```text
https://host.tailnet.example/<object-key>
```

Il ne doit plus être utilisé dans des exports destinés au web public : son DNS est fourni par MagicDNS et n'est pas publié sur Internet.

## Pourquoi utiliser `/media`

Le sous-domaine `assets.jeremiealcaraz.com` a été évalué pendant #601. Un CNAME Cloudflare vers le tunnel Hawthorn ne suffit pas avec la configuration distante actuelle du tunnel : Cloudflare répond 404 tant que le hostname n'est pas ajouté à la configuration Zero Trust du tunnel.

La route same-origin `/media` :

- réutilise le hostname public déjà déclaré et surveillé ;
- évite une deuxième configuration DNS/tunnel et un nouveau point de panne ;
- évite les restrictions navigateur public-vers-réseau-privé ;
- conserve les clés d'objets Garage inchangées ;
- se retire facilement sans toucher au stockage.

## Cache et méthodes

Seules les méthodes `GET` et `HEAD` sont acceptées. Les autres reçoivent HTTP 405.

Les réponses réussies utilisent une courte fraîcheur navigateur (`max-age=300`) et une fenêtre `stale-while-revalidate` d'un jour. Les clés éditoriales peuvent rester stables lorsqu'une cover est remplacée : elles ne sont donc pas marquées `immutable`.

Les réponses 404 sont envoyées avec `Cache-Control: no-store`.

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

Vérification locale du routage depuis Hawthorn :

```bash
curl -fsSI \
  -H 'Host: jeremiealcaraz.com' \
  http://127.0.0.1/media/blog/productivite-douce/cover.webp
```

## Déploiement

Respecter le workflow cache-first du dépôt :

1. commit et push sur `main` ;
2. build de `nixosConfigurations.hawthorn` sur Magnolia ;
3. switch sur Hawthorn depuis son checkout `/etc/nixos`, en substituant depuis le cache Magnolia ;
4. exécuter le smoke public.

Ne pas builder Hawthorn depuis Marigold.

## Rollback

1. Revenir au commit Hawthorn précédent et redéployer avec le workflow cache-first.
2. Conserver `svc:j12z-assets -> lotus:3902` : cet endpoint n'est pas modifié par la route publique.

Le rollback ne touche ni les objets Garage, ni les clés d'objet, ni les backups.

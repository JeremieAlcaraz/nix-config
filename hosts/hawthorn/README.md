# Hawthorn

Gateway centralisé pour les services web publics. Hawthorn exécute Caddy derrière un tunnel Cloudflare et reste le point d'entrée de `jeremiealcaraz.com`.

## Origine publique des médias J12Z

Les images éditoriales vivent dans le bucket Garage `j12z-assets`, servi depuis le CT Lotus sur le port website `3902`.

Flux public :

```text
https://assets.jeremiealcaraz.com/<object-key>
  -> Cloudflare (DNS, TLS et proxy)
  -> tunnel Hawthorn 2e8721a4-346c-4d77-9e71-5473270da049
  -> Caddy virtual host assets.jeremiealcaraz.com
  -> http://lotus:3902/<object-key>
     Host: host.tailnet.example
```

Garage sélectionne le bucket website depuis le hostname. Hawthorn conserve donc le header `Host` de l'alias Garage tout en exposant une URL publique sous le domaine principal.

L'endpoint Tailscale suivant reste un alias de compatibilité pendant la migration des consommateurs :

```text
https://host.tailnet.example/<object-key>
```

Il ne doit plus être utilisé comme origine dans des exports destinés au web public.

## Gestion DNS

Le record attendu est un CNAME Cloudflare proxifié :

```text
assets.jeremiealcaraz.com
  -> 2e8721a4-346c-4d77-9e71-5473270da049.cfargotunnel.com
```

Le script est idempotent et fonctionne en dry-run par défaut :

```bash
CLOUDFLARE_API_TOKEN=... ./hosts/hawthorn/scripts/ensure-assets-dns.sh
CLOUDFLARE_API_TOKEN=... ./hosts/hawthorn/scripts/ensure-assets-dns.sh apply
```

Le token doit disposer des droits de lecture de zone et d'édition DNS. Ne jamais le stocker en clair dans le dépôt ou les logs.

## Cache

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

Vérification locale du vhost depuis Hawthorn avant création DNS :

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
4. appliquer le record DNS avec le script déclaré ;
5. exécuter le smoke public.

Ne pas builder Hawthorn depuis Marigold.

## Rollback

1. Supprimer ou désactiver le record `assets.jeremiealcaraz.com` dans Cloudflare.
2. Revenir au commit Hawthorn précédent et redéployer avec le workflow cache-first.
3. Conserver `svc:j12z-assets -> lotus:3902` : cet endpoint n'est pas modifié par cette route publique.

Le rollback ne touche ni les objets Garage, ni les clés d'objet, ni les backups.

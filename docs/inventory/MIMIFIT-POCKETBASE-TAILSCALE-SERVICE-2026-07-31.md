# Certification du service Tailscale privé MimiFit PocketBase — 2026-07-31

Issue : infra #667

Bloque : `jeremiealcaraz/mimifit#164`

Commits : `59dac059`, `efa58f59`

## Résultat

**PASS** — PocketBase reste lié exclusivement à `127.0.0.1:8090` sur Anemone et
est accessible dans le tailnet via :

```text
https://host.tailnet.example/
```

La publication est déclarée sous `svc:mimifit-pocketbase`, écoute en HTTPS 443
et transmet vers `http://127.0.0.1:8090`.

## Frontières vérifiées

- service host : `anemone`, identité taguée `tag:newmachine` ;
- auto-approbation : `tag:newmachine` uniquement ;
- accès : `autogroup:members` vers `svc:mimifit-pocketbase:443` ;
- TailVIP : `192.0.2.20` et `fd7a:115c:a1e0::4538:900e` ;
- aucun bind PocketBase sur `0.0.0.0`, l'adresse Tailscale ou l'adresse LAN ;
- aucun Tailscale Funnel activé ;
- aucun changement de Garage, PocketBase `pb_data`, utilisateur applicatif ou
  données personnelles ;
- aucun secret ajouté à Git ou affiché par les commandes de certification.

## Vérifications réalisées

### Déclaration et politique

```text
just ts-policy-sync
No policy changes needed.
```

La première application a ajouté exactement :

```text
autoApprovers.services[svc:mimifit-pocketbase] = [tag:newmachine]
grants: autogroup:members -> svc:mimifit-pocketbase:443
```

Les répétitions de `ts-service-add` n'ont produit aucun changement de politique.

### Endpoint

```text
tailscale ping host.tailnet.example
pong from anemone

GET /api/health
HTTP 200
{"message":"API is healthy.","code":200,"data":{}}
```

Trois lectures HTTPS successives ont retourné le même résultat. Les collections
sans session PocketBase n'ont exposé aucun enregistrement ; la collection users
a refusé la liste avec HTTP 403.

L'auto-approbation du service host est asynchrone : le premier message CLI
indiquait une approbation en attente, puis le TailVIP et HTTPS sont devenus
joignables sans action manuelle après convergence de la politique.

### Runtime Anemone

`just anemone-check` a validé :

- placement et identité CT132 ;
- service natif `mimifit-pocketbase.service` actif ;
- unique listener `127.0.0.1:8090` ;
- configuration Serve contenant uniquement `svc:mimifit-pocketbase` ;
- proxy exact vers `http://127.0.0.1:8090` ;
- absence de Funnel et de runtime OCI ;
- base PocketBase intègre, 17 migrations, zéro utilisateur applicatif ;
- sauvegarde Restic chiffrée valide.

### Rollback ciblé

Le nouveau golden path suivant a été exécuté :

```text
just ts-service-drain mimifit-pocketbase root@anemone apply
```

Résultats :

- l'endpoint HTTPS 443 MimiFit est devenu indisponible ;
- les autres configurations Serve et l'identité Tailscale n'ont pas été
  réinitialisées ;
- PocketBase est resté actif sur loopback et ses données sont restées inchangées ;
- `just ts-service-add mimifit-pocketbase root@anemone 8090 tag:newmachine` a
  restauré l'endpoint ;
- `/api/health` et `just anemone-check` ont repassé après restauration.

`tailscale serve reset`, `tailscale up --reset` et Funnel n'ont jamais été
utilisés.

## Tests dépôt

```text
bash tests/inventory/test-mimifit-pocketbase-tailscale-service.sh
bash tests/inventory/test-anemone-promotion.sh
just ts-policy-sync
just anemone-check
```

Tous les tests ont réussi.

## Documentation officielle consultée

- Tailscale Services, validée par Tailscale le 2 février 2026 ;
- référence `tailscale serve` ;
- référence `tailscale funnel`, validée le 26 janvier 2026 ;
- OpenAPI Tailscale v2 pour l'état d'approbation des service hosts.

## Suite

L'endpoint réseau requis par MimiFit #169 est prêt. Aucune synchronisation
Android et aucun cutover personnel ne sont activés par cette certification.

# content-dev

## Rôle

Préparer Bluebell pour le développement live de `~/code/j12zcontent/apps/kiwifs` contre le contenu canonique `~/code/j12zcontent/content`.

Cette déclaration appartient à la frontière machine de l’issue infra #721. Elle installe les prérequis et crée les répertoires ; elle ne lance pas encore Air, Vite ou Mutagen.

## Runtime

- Host : `bluebell`
- Utilisateur : `contentdev`
- Runtime déclaré : `process-compose`
- API réservée : `3333`
- UI Vite réservée : `5174`
- Miroir futur : `/srv/j12zcontent/repo`
- État dérivé : `/var/lib/content-dev`
- Cache : `/var/cache/content-dev`

Les versions et checksums sont centralisés dans [`runtime-versions.env`](./runtime-versions.env). [`bootstrap.sh`](./bootstrap.sh) télécharge exclusivement les distributions officielles épinglées, vérifie chaque SHA-256 avant installation et converge les permissions.

## Frontière des stories

- infra #721 : LXC et prérequis ;
- infra #722 : session Mutagen automatique Marigold → Bluebell ;
- infra #723 : services persistants Process Compose, Air et Vite ;
- j12zcontent #136 : compatibilité applicative du stack distant.

## Secrets et sauvegarde

Aucun secret durable n’est requis. Les futurs `.env` locaux restent hors Git et hors Mutagen.

Les données sont reconstructibles : le checkout local et Git restent autoritatifs. Aucun backup Bluebell n’est requis.

## Vérification

Le check runtime est strictement read-only :

```bash
./check.sh
```

Il est normalement transmis au CT par `hosts/bluebell/scripts/check.sh`.

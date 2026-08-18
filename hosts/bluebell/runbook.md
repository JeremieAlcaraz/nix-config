# Runbook — Bluebell

## Rôle

Bluebell est le LXC permanent de développement live J12Z Content. Marigold reste l’unique checkout Git ; Bluebell contient une réplique Mutagen destructible et un runtime systemd → Process Compose → Air/Vite.

## Reconstruction complète

### 1. Vérifier la déclaration

```bash
cd ~/code/infra
just lxc-host-layout-check bluebell full
just inventory-validate --strict
just host-provision bluebell
just host-apply bluebell
```

Ces commandes sont sans mutation distante par défaut.

### 2. Provisionner le LXC

Après commit/push et approbation explicite :

```bash
LXC_TAILSCALE_AUTHKEY_FILE=/chemin/local/key \
  just host-provision bluebell apply
```

Le provider crée CT 155 sur Daisy depuis l’archive Debian épinglée, applique les ressources et rejoint Tailscale. Aucun service public n’est créé.

### 3. Installer les prérequis initiaux

Ce mode spécial brise volontairement le cycle de première reconstruction : il crée `contentdev` avant que #722 ne pose son marqueur group-owned.

```bash
just host-apply bluebell prerequisites
```

Il installe les versions checksum-pinnées de Go, Node.js, Air et Process Compose, puis crée :

```text
/srv/j12zcontent/repo
/var/lib/content-dev
/var/cache/content-dev
```

Il ne crée et ne démarre aucun runtime Air/Vite.

### 4. Installer le miroir Mutagen

Depuis Marigold :

```bash
just content-dev-sync-apply apply
just content-dev-sync-smoke
just content-dev-sync-check
```

La session `j12z-content-bluebell` réplique `~/code/j12zcontent` vers `/srv/j12zcontent/repo` en `one-way-replica` et pose `.CONTENT_DEV_MUTAGEN_MIRROR` root-owned mode `0444`. Toute écriture Beta est écrasée ou supprimée.

### 5. Installer le runtime permanent

```bash
just host-apply bluebell apply
```

L’apply :

1. flush et vérifie Mutagen ;
2. reconverge les prérequis checksum-pinnés ;
3. télécharge les modules Go et exécute `npm ci` dans les caches distants ;
4. restaure `ui-dist.tar.gz`, l’artefact embarqué vendored nécessaire au build Go, tandis que Vite sert toujours les sources ;
5. valide l’unité avec `systemd-analyze verify` ;
6. valide le profil avec `process-compose --dry-run` ;
7. active et démarre `content-dev.service` ;
8. attend les healthchecks backend et UI sur loopback.

### 6. Publier le service de développement privé

Après l’apply local et avec une approbation explicite pour la mutation Tailscale :

```bash
just ts-service-add dev-content root@bluebell 5174 tag:newmachine http tailscale-ssh
```

Cette commande synchronise la politique, garantit l’identité `svc:dev-content`, l’annonce depuis Bluebell et termine HTTPS avant de relayer vers `http://127.0.0.1:5174`. Elle ne crée ni Funnel ni exposition publique.

Valider ensuite :

```bash
tailscale ping -c 1 host.tailnet.example
curl -fsS https://host.tailnet.example/health
just content-dev-runtime-check
```

## Exploitation

```bash
just content-dev-runtime-status
just content-dev-runtime-logs
just content-dev-runtime-check
just content-dev-runtime-smoke
just content-dev-runtime-restart
```

URL navigateur :

```text
https://host.tailnet.example
```

Le backend `127.0.0.1:3333` n’est pas exposé ; Vite relaie les routes API. Le serveur Process Compose est désactivé.

## Vérification

```bash
just content-dev-sync-check
just host-check bluebell
just content-dev-runtime-check
```

Les checks confirment le CT, Tailscale, `svc:dev-content`, les versions, le marqueur, systemd, les processus, les healthchecks et les listeners loopback. `content-dev-runtime-smoke` provoque des arrêts bornés de Vite, du backend puis de Process Compose, et vérifie leur reprise derrière le service HTTPS.

## Pannes courantes

### Le CT est absent

`just host-check bluebell` échoue avant toute tentative SSH. Rejouer le provisioning uniquement avec une nouvelle auth key Tailscale explicitement approuvée.

### La session Mutagen est déconnectée

```bash
just content-dev-sync-status
just content-dev-sync-resume
just content-dev-sync-flush
```

Le LaunchAgent retente toutes les 60 secondes. Ne pas recréer la session tant qu’un resume suffit.

### Air ou Vite échoue

```bash
just content-dev-runtime-logs
just content-dev-runtime-check
```

Corriger exclusivement dans `~/code/j12zcontent` sur Marigold. Process Compose applique un restart illimité avec backoff ; systemd protège le superviseur lui-même.

### Le miroir ou les caches sont corrompus

Ils ne sont pas sauvegardés. Après approbation explicite : arrêter le runtime, arrêter la session Mutagen, supprimer uniquement les chemins dérivés ciblés, puis rejouer les étapes 4 et 5. Ne jamais éditer Beta ni y lancer Git.

## Limites

- seul le service privé `svc:dev-content` est autorisé ; aucun Funnel, Cloudflare ou accès public ;
- aucune modification d’Azalea, Acacia ou des dotfiles ;
- aucune publication production ;
- aucun reboot ou effacement implicite.

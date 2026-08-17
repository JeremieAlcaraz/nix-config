# Runbook — Bluebell

## Rôle

Bluebell fournit la frontière machine du développement live de J12Z Content. Le host et ses prérequis checksum-pinnés relèvent de #721. La synchronisation Mutagen `one-way-replica` pilotée depuis Marigold relève de #722 ; le service Air/Vite permanent appartient à #723.

## Reconstruction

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

Après commit/push et approbation explicite du plan runtime :

```bash
LXC_TAILSCALE_AUTHKEY_FILE=/chemin/local/key \
  just host-provision bluebell apply
```

Le provider crée CT 155 sur Daisy depuis l’archive Debian épinglée, applique les ressources et rejoint Tailscale. Il conserve le CT en cas d’échec pour diagnostic et ne publie aucun service.

### 3. Installer les prérequis

Après validation séparée du provisioning :

```bash
just host-apply bluebell
just host-apply bluebell apply
```

L’apply installe les paquets système minimaux, puis les versions checksum-pinnées de Go, Node.js LTS, Air et Process Compose. Il crée l’utilisateur non privilégié `contentdev` et les chemins reconstructibles :

```text
/srv/j12zcontent/repo
/var/lib/content-dev
/var/cache/content-dev
```

### 4. Installer le miroir Mutagen

Après commit/push du contrat #722 et approbation runtime séparée, depuis Marigold :

```bash
just content-dev-sync-apply
just content-dev-sync-apply apply
just content-dev-sync-smoke
```

L’apply installe la release Mutagen officielle épinglée sous `~/.local/libexec/content-dev-sync`, enregistre le LaunchAgent `com.j12z.content-dev-sync`, crée ou reprend la session `j12z-content-bluebell` et pose le marqueur distant ignoré `.CONTENT_DEV_MUTAGEN_MIRROR`.

Le contrat est strictement unidirectionnel : `~/code/j12zcontent` est Alpha et `/srv/j12zcontent/repo` est Beta. Toute écriture Beta est écrasée ou supprimée. Les ignores sont figés lors de la création de la session ; leur évolution exige une revue puis un reset explicite.

### 5. Vérifier

```bash
just content-dev-sync-check
just host-check bluebell
```

Les checks sont read-only. Ils vérifient la frontière Proxmox et Tailscale, les versions des outils, l’utilisateur runtime, le LaunchAgent, la session connectée, le mode `one-way-replica`, le marqueur root-owned et l’absence d’unités systemd en échec.

## Versions runtime

La source machine-readable est `services/content-dev/runtime-versions.env`. Les checksums proviennent des distributions officielles Go et Node.js et des releases officielles Air et Process Compose.

Toute mise à jour doit modifier version et checksum ensemble, passer ShellCheck, puis être testée par un apply et un host check dédiés.

## Pannes courantes

### Le CT est absent

`just host-check bluebell` échoue avant toute tentative SSH. Rejouer le provisioning uniquement après confirmation explicite avec une nouvelle auth key Tailscale par fichier.

### Tailscale SSH ne répond pas

Vérifier l’état du CT depuis Daisy et l’identité `bluebell` sans réauthentifier, reset ou republier Tailscale implicitement.

### Un téléchargement ne correspond pas au checksum

L’apply s’arrête avant installation. Ne jamais contourner `sha256sum`; vérifier la release officielle et mettre à jour le contrat dans une modification revue.

### Le miroir ou les caches sont corrompus

Ils ne sont pas sauvegardés. Arrêter le futur runtime Air/Vite, mettre en pause `just content-dev-sync-stop`, supprimer uniquement les chemins dérivés explicitement ciblés, puis reprendre ou reconstruire #722 et #723. La destruction complète du CT reste une opération séparée avec approbation explicite.

### La session est déconnectée

```bash
just content-dev-sync-status
just content-dev-sync-resume
just content-dev-sync-flush
```

Le LaunchAgent retente toutes les 60 secondes et le daemon Mutagen reconnecte automatiquement Beta. Ne jamais recréer la session tant qu’un simple resume suffit.

## Limites de cette story

- aucun service Air/Vite ;
- aucun Tailscale Serve/VIP ni exposition publique ;
- aucune modification d’Azalea ou d’Acacia ;
- aucune publication production ;
- aucune destruction automatisée.

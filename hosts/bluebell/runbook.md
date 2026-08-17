# Runbook — Bluebell

## Rôle

Bluebell fournit la frontière machine du développement live de J12Z Content. Cette story installe uniquement le host et ses prérequis checksum-pinnés. La synchronisation Mutagen appartient à infra #722 ; le service Air/Vite permanent appartient à infra #723.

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

### 4. Vérifier

```bash
just host-check bluebell
```

Le check est read-only. Il vérifie la frontière Proxmox et Tailscale, les versions des outils, l’utilisateur runtime, les permissions et l’absence d’unités systemd en échec.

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

Ils ne sont pas sauvegardés. Arrêter le futur runtime Air/Vite, supprimer uniquement les chemins dérivés explicitement ciblés, puis rejouer #722 et #723. La destruction complète du CT reste une opération séparée avec approbation explicite.

## Limites de cette story

- aucune session Mutagen automatique ;
- aucun service Air/Vite ;
- aucun Tailscale Serve/VIP ni exposition publique ;
- aucune modification d’Azalea ou d’Acacia ;
- aucune publication production ;
- aucune destruction automatisée.

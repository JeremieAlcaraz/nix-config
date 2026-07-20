# Inventaire LXC — crocus

Dernière inspection : 2026-07-19 depuis `marigold` via commandes read-only `ssh crocus`, `pct list`, `pct config` et `pct exec`, complétée par le provisioning déclaré de `anemone` CT132. Les CT 116–119 ont été renommés dans Proxmox, l'OS et Tailscale ; leurs tags et ceux de tous les guests Crocus sont documentés dans [`crocus-guest-tags.md`](./crocus-guest-tags.md).

Objectif : capturer l'état réel des conteneurs LXC hébergés par `crocus` avant leur déclaration complète sous `hosts/<flower>/` et avant tout renommage Proxmox/OS/Tailscale.

## Résumé

| CTID | Nom actuel | Nom cible proposé | État | Lifecycle | Rôle | Pourquoi il existe |
|---:|---|---|---|---|---|---|
| 106 | `seedling` | `seedling` | stopped, template | `template` | Template Debian LXC Tailscale-ready | Base sensible pour créer rapidement des clones LXC avec SSH, Tailscale et `/dev/net/tun`. |
| 109 | absent (`foxglove` déclaré) | `foxglove` | missing | `archived-poc` | PoC SurrealDB | Dérive préexistante détectée le 2026-07-19 : CT109 absent de Proxmox alors que l'inventaire le déclare arrêté. |
| 110 | `calendula` | `calendula` | running | `production` | Daemon personnel de rappels | Planifie et envoie les rappels indépendamment de pi/Telegram, avec stockage SQLite persistant. |
| 112 | `aster` | `aster` | running | `sandbox` | Sandbox AI/dev/browser | Environnement de test pour agents, navigateur headless ou automatisation légère. |
| 113 | `hyacinth` | `hyacinth` | running | `production` / `lab` | Runner Hermes gateway | Fait tourner Hermes Agent en mode gateway pour messagerie distante. |
| 114 | `camellia` | `camellia` | running | `production` | Backoffice privé j12z | Sert `admin.jeremiealcaraz.com` et proxy `/api/*` vers `mimosa`. Déjà aligné avec la convention fleurs. |
| 115 | `clover` | `clover` | running | `production` | CLIProxyAPI / Codex proxy | Expose un proxy CLIProxyAPI via Tailscale Serve pour usages Codex. |
| 116 | `bellflower` | `bellflower` | running | `production` | Matrix Google Messages bridge | Anciennement `tmp-gmessages-bridge`; porte l'intégration Google Messages. |
| 117 | `fuchsia` | `fuchsia` | running | `production` | Matrix Meta bridge | Anciennement `tmp-meta-bridge`; porte l'intégration Meta. |
| 118 | `larkspur` | `larkspur` | running | `production` | Matrix homeserver | Anciennement `matrix-core`; porte le service Tailscale `svc:matrix`. |
| 119 | `carnation` | `carnation` | running | `production` | Matrix Instagram bridge | Anciennement `tmp-instagram-bridge`; porte l'intégration Instagram. |
| 132 | `anemone` | `anemone` | running | `production` | Host privé PocketBase MimiFit | Full clone de `seedling`, déclaré sous `hosts/anemone/`; runtime PocketBase non encore déployé. |

## Convention cible

Les conteneurs LXC long-lived de `crocus` doivent être considérés comme des hosts first-class du repo :

```txt
hosts/<flower>/
  README.md
  inventory.yaml
  runbook.md
  scripts/
    apply.sh
    check.sh
```

Le parent d'exécution et le provider de création restent déclarés dans chaque inventaire :

```yaml
platform:
  type: proxmox-lxc
  provider: pve-ct-provider
  provider_repo: ~/code/pve-ct-provider
  proxmox_node: crocus
  ctid: <id>
  template_id: 106
```

Les noms actuels doivent rester dans `legacy_names` tant que la migration n'est pas terminée. Les CT observés sur `crocus` ont été provisionnés via le skill `/skill:pve-ct-provider` ; cette origine doit rester explicite dans les futurs `hosts/<flower>/inventory.yaml`.

## Détails par conteneur

### CT 106 — `seedling`

- État : `stopped`, marqué `template: 1`.
- Lifecycle cible : `template`.
- Ressources : 2 cores, 2048 MiB RAM, 2048 MiB swap, rootfs 100 GiB.
- Rootfs : `local-zfs:basevol-106-disk-0`.
- Réseau : DHCP sur `vmbr0`.
- LXC : unprivileged, nesting activé, `/dev/net/tun` monté.
- Fichiers/unités notables inspectés offline :
  - `/etc/systemd/system/tailscale-template-autojoin.service`
  - `/etc/systemd/system/ssh-hostkeys-firstboot.service`
  - `/etc/systemd/system/ssh.service.d/10-generate-hostkeys.conf`
  - `/etc/tailscale-template/authkey` présent, secret sensible, non affiché.

Pourquoi il existe : fournir une base clone-and-boot pour créer des LXC Debian immédiatement joignables via Tailscale SSH.

Notes :

- Le CT contient un mécanisme d'auto-join Tailscale ; toute documentation ou sauvegarde doit éviter d'exposer l'auth key.
- Les clones observés 112 et 113 utilisent un rootfs issu de `basevol-106-disk-0`.

### CT 109 — `foxglove`

- État observé le 2026-07-19 : absent de `pct list` et sans configuration `nodes/crocus/lxc/109.conf`.
- État déclaré restant : `stopped`; `just crocus-lxc-check` remonte donc volontairement cette dérive préexistante.
- Lifecycle cible : `archived-poc`.
- Ressources : 2 cores, 2048 MiB RAM, 2048 MiB swap, rootfs 100 GiB.
- Réseau : DHCP sur `vmbr0`.
- LXC : unprivileged, nesting activé, `/dev/net/tun` monté.
- Service offline : `/etc/systemd/system/surrealdb.service`.
- Données : `/var/lib/surrealdb/data.db/`.
- Commande de service observée : SurrealDB bind `0.0.0.0:8000`, backend `surrealkv:///var/lib/surrealdb/data.db`.
- Risque : l'historique indique une configuration initiale avec credentials faibles `root/root`; ne pas relancer tel quel sans durcissement.

Pourquoi il existe : PoC SurrealDB créé pour expérimentation. Décision actuelle : le garder comme archive stoppée pour test futur, sans démarrage ni exposition réseau avant une tâche dédiée de hardening/test.

### CT 110 — `calendula`

- État : `running`.
- Lifecycle cible : `production`.
- Ressources : 1 core, 1024 MiB RAM, 2048 MiB swap, rootfs 100 GiB.
- IP LAN : `192.0.2.10`.
- IP Tailscale : `192.0.2.20`.
- MagicDNS actuel : `host.tailnet.example`.
- Tailscale Serve : aucun.
- Ports écoutés :
  - SSH : `0.0.0.0:22`, `[::]:22`
  - reminderd : `*:8787`
  - tailscaled : UDP `41641` et sockets locaux Tailscale.
- Process métier : `/opt/reminderd/reminderd`.
- Unit métier : `/etc/systemd/system/reminderd.service`.
- Chemins runtime :
  - `/opt/reminderd/.env` secret runtime, non versionnable ;
  - `/opt/reminderd/reminders.sqlite` base SQLite ;
  - `/opt/reminderd/README.md` documentation applicative locale.

Pourquoi il existe : découpler le timing des rappels de pi. pi/Telegram déposent une demande, puis `reminderd` stocke et déclenche les notifications même si pi est fermé ou redémarré.

### CT 112 — `aster`

- État : `running`.
- Lifecycle cible : `sandbox`.
- Ressources : 2 cores, 2048 MiB RAM, 2048 MiB swap, rootfs 100 GiB.
- Rootfs : clone lié depuis `basevol-106-disk-0`.
- IP LAN : `192.0.2.10`.
- IP Tailscale : `192.0.2.20`.
- MagicDNS actuel : `host.tailnet.example`.
- Tailscale Serve : aucun.
- Ports écoutés :
  - SSH : `*:22`
  - Avahi/mDNS : UDP `5353` et ports dynamiques
  - tailscaled : UDP `41641` et sockets locaux Tailscale.
- Process notables : `avahi-daemon`, `polkitd`, `upowerd`.
- Paquets manuels notables inspectés : `chromium`, `xvfb`, `neovim`, `tmux`, `python3`, `tailscale`.

Pourquoi il existe : environnement généraliste pour expérimentation AI/dev, automatisation navigateur/headless et outillage agent. Aucun service métier permanent n'a été observé.

Note : son statut doit rester explicitement `sandbox` ou devenir disposable ; il ne faut pas le traiter comme production sans owner/runtime clair.

### CT 113 — `hyacinth`

- État : `running`.
- Lifecycle cible : `production` ou `lab`, à confirmer.
- Ressources : 2 cores, 2048 MiB RAM, 2048 MiB swap, rootfs 100 GiB.
- Rootfs : clone lié depuis `basevol-106-disk-0`.
- IP LAN : `192.0.2.10`.
- IP Tailscale : `192.0.2.20`.
- MagicDNS actuel : `host.tailnet.example`.
- Tailscale Serve : aucun.
- Ports écoutés :
  - SSH : `0.0.0.0:22`, `[::]:22`
  - tailscaled : UDP `41641` et sockets locaux Tailscale.
- Process métier : `/root/c/agents/harness/hermes/hermes-agent/venv/bin/python -m hermes_cli.main gateway run --replace`.
- Chemin source/runtime : `/root/c/agents/harness/hermes`.
- Provider : `pve-ct-provider` (`~/code/pve-ct-provider`).
- Source déclarative : `hosts/hyacinth/`.
- Service systemd métier cible : `hermes-gateway.service`.

Pourquoi il existe : faire tourner Hermes Agent en mode gateway pour usage distant via messagerie.

Note : #203 déclare le service systemd `hermes-gateway.service` et les scripts `provision` / `sync-runtime` / `apply` / `check` pour rendre le runner reconstructible depuis `marigold` sans renommage Proxmox/Tailscale.

### CT 114 — `camellia`

- État : `running`.
- Lifecycle cible : `production`.
- Ressources : 1 core, 1024 MiB RAM, 2048 MiB swap, rootfs 100 GiB.
- IP LAN : `192.0.2.10`.
- IP Tailscale : `192.0.2.20`.
- MagicDNS actuel : `host.tailnet.example`.
- Domaine public : `admin.jeremiealcaraz.com`.
- Tailscale Serve : aucun ; Caddy bind directement l'IP Tailscale.
- Ports écoutés :
  - SSH : `0.0.0.0:22`, `[::]:22`
  - HTTP/HTTPS Caddy sur Tailscale : `192.0.2.20:80`, `192.0.2.20:443`
  - Caddy admin local : `127.0.0.1:2019`
  - tailscaled : UDP `41641` et sockets locaux Tailscale.
- Process métier : `/usr/local/bin/caddy-custom run --config /etc/caddy/Caddyfile`.
- Chemins runtime :
  - `/srv/j12z-admin/current`
  - `/srv/j12z-admin/releases`
  - `/srv/j12z-admin/shared`
  - `/etc/j12z-admin/cloudflare.env` secret runtime
  - `/etc/j12z-admin/cert-alert.env` secret runtime
- Units métier :
  - `caddy.service`
  - `admin-cert-expiry-check.service`
  - `admin-cert-expiry-check.timer`
- Provider : `pve-ct-provider` (`~/code/pve-ct-provider`).
- Source déclarative existante : `hosts/camellia/`.

Pourquoi il existe : host privé du backoffice `j12zdotcom`, servant le frontend admin et proxifiant `/api/*` vers `mimosa` (`192.0.2.20:3000`).

Note : `camellia` est déjà conforme à la convention fleurs ; il sert de modèle pour les autres CT.

### CT 115 — `clover`

- État : `running`.
- Lifecycle cible : `production`.
- Ressources : 2 cores, 2048 MiB RAM, 2048 MiB swap, rootfs 100 GiB.
- IP LAN : `192.0.2.10`.
- IP Tailscale : `192.0.2.20`.
- MagicDNS actuel : `host.tailnet.example`.
- Tailscale Serve :
  - `https://host.tailnet.example` tailnet only
  - proxy `/` vers `http://127.0.0.1:9768`
- Ports écoutés :
  - SSH : `*:22`
  - CLIProxyAPI : `*:9768`
  - Tailscale HTTPS Serve : `192.0.2.20:443`, IPv6 Tailscale `:443`
  - tailscaled : UDP `41641` et sockets locaux Tailscale.
- Process métier : `/usr/local/bin/cliproxyapi -config /etc/cliproxyapi/config.yaml`.
- Provider : `pve-ct-provider` (`~/code/pve-ct-provider`).
- Source déclarative : `hosts/clover/`.
- Unit métier : `/etc/systemd/system/cliproxyapi-codex.service`.
- Chemins runtime :
  - `/etc/cliproxyapi/config.yaml` contient des valeurs sensibles, ne pas versionner tel quel ;
  - `/var/lib/cliproxyapi/auth/` contient l'état d'auth ;
  - `/var/lib/cliproxyapi/auth/logs/` contient les logs runtime.

Pourquoi il existe : fournir un proxy CLIProxyAPI utilisable par Codex via le tailnet.

## Vue réseau rapide

| CTID | Host actuel | LAN IPv4 | Tailscale IPv4 | MagicDNS actuel | Endpoint métier |
|---:|---|---|---|---|---|
| 106 | `seedling` | DHCP, arrêté | n/a | n/a | n/a |
| 109 | `foxglove` | DHCP, arrêté | n/a | n/a | SurrealDB `:8000` si relancé |
| 110 | `calendula` | `192.0.2.10` | `192.0.2.20` | `host.tailnet.example` | HTTP `:8787` |
| 112 | `aster` | `192.0.2.10` | `192.0.2.20` | `host.tailnet.example` | pi worker / tâches détachées |
| 113 | `hyacinth` | `192.0.2.10` | `192.0.2.20` | `host.tailnet.example` | Hermes gateway process, pas de port public observé |
| 114 | `camellia` | `192.0.2.10` | `192.0.2.20` | `host.tailnet.example` | `https://admin.jeremiealcaraz.com` |
| 115 | `clover` | `192.0.2.10` | `192.0.2.20` | `host.tailnet.example` | `https://host.tailnet.example` |
| 116 | `bellflower` | DHCP | `192.0.2.20` | `host.tailnet.example` | Google Messages bridge / Matrix ports |
| 117 | `fuchsia` | DHCP | `192.0.2.20` | `host.tailnet.example` | Meta bridge / Matrix ports |
| 118 | `larkspur` | DHCP | `192.0.2.20` | `host.tailnet.example` | `https://host.tailnet.example` |
| 119 | `carnation` | DHCP | `192.0.2.20` | `host.tailnet.example` | Instagram bridge / Matrix port |
| 132 | `anemone` | `192.0.2.10` | `192.0.2.20` | `host.tailnet.example` | Aucun runtime applicatif ; PocketBase `:8090` absent |

### CT 132 — `anemone`

- État : `running`, `onboot=1`.
- Lifecycle : `production`.
- Ressources : 2 cores, 2048 MiB RAM, 2048 MiB swap, rootfs 100 GiB.
- Clone : full clone indépendant de `basevol-106-disk-0`.
- IP LAN : `192.0.2.10`.
- IP Tailscale : `192.0.2.20`.
- MagicDNS : `host.tailnet.example`.
- Tags : `crocus;ct;production;anemone;pocketbase`.
- Provider : `pve-ct-provider` (`~/code/pve-ct-provider`).
- Source déclarative : `hosts/anemone/`.
- Entrée Notion Machines : `anemone 🟢`, VMID 132, parent `crocus`.
- Services de base validés : SSH et Tailscale actifs, aucune unité systemd en échec.
- Runtime applicatif : aucun ; PocketBase, son unité systemd et `pb_data` appartiennent aux issues suivantes.
- Frontière : LXC Proxmox uniquement ; aucun Docker, Podman, containerd ou runtime OCI installé.

Pourquoi il existe : fournir le host privé, reconstructible et isolé sur lequel PocketBase deviendra progressivement la source de vérité MimiFit après les validations de migration et de restauration.

## Recommandations pour les issues suivantes

1. Formaliser la convention dans `ops/proxmox/README.md` : hosts LXC first-class sous `hosts/<flower>/`, parent `crocus` dans `inventory.yaml`, anciens noms en `legacy_names`.
2. Créer les scaffolds `hosts/seedling`, `hosts/foxglove`, `hosts/calendula`, `hosts/aster`, `hosts/hyacinth`, `hosts/clover`.
3. Déclarativiser d'abord les services actifs et utiles : `calendula`, `hyacinth`, `clover`.
4. Traiter `foxglove` séparément avant tout redémarrage : vérifier données, credentials, besoin réel.
5. N'appliquer les renommages Proxmox/OS/Tailscale qu'après scripts dry-run et validation SSH/MagicDNS.

## Commandes de vérification utilisées

```bash
ssh crocus pct list
ssh crocus pct config <ctid>
ssh crocus pct exec <ctid> -- hostname -I
ssh crocus pct exec <ctid> -- tailscale status --self
ssh crocus pct exec <ctid> -- tailscale serve status
ssh crocus pct exec <ctid> -- ss -ltnup
ssh crocus pct exec <ctid> -- ps -eo comm,args --sort=comm
ssh crocus pct mount <ctid>
ssh crocus pct unmount <ctid>
```

Toutes les inspections étaient read-only ; aucun service, hostname, config Tailscale ou état Proxmox n'a été modifié.

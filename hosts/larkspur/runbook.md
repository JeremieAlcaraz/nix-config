# Runbook — Larkspur

Larkspur is Crocus LXC 118 and owns the production Matrix core workload under `services/matrix-core/`.

## Read-only check

```bash
just host-check larkspur
```

The check confirms the Proxmox container boundary only. Runtime configuration remains external.

## Encrypted backup

The declared contract lives in `services/matrix-core/backup/` and targets:

```text
rclone:gdrive_crocus:larkspur-matrix-core
```

Offline plans:

```bash
just larkspur-backup-setup
just larkspur-backup-restore-smoke
```

The staging operation pauses only `matrix-core-tuwunel`, unpauses it before upload and copies the RocksDB/media tree, appservice registrations, env/admin session and TLS material. Generated Element Web configuration is recreated from the protected `.env` and is not durable backup input. Setup, first pause/snapshot, isolated restore and timer activation remain separate approval boundaries.

## Operations and recovery

No full application apply entrypoint is declared. Preserve data and credentials by default. Backup setup is separate from application deployment and never recreates containers. Reconstruction or service mutation requires a separate reviewed plan: restore the verified `larkspur-matrix-core` snapshot (which preserves the server signing identity), then verify Matrix health read-only. Never run two live homeservers from the same restored identity simultaneously.

## Réparation Element et démarrage automatique

Le CT a déjà `onboot: true`. À l'intérieur, `containerd` et `tailscaled` sont
activés ; les conteneurs utilisent `restart=unless-stopped`. Cette politique ne
peut pas réparer un bind mount dont le fichier source a disparu.

Le dépôt runtime `~/code/matrix` fournit désormais :

- `matrix-core/ct/prepare-element-config.sh` : recrée uniquement les fichiers
  générés manquants depuis la `.env` protégée, sans écraser les réglages existants ;
- `matrix-core/ct/systemd/matrix-element-config.service` et le drop-in containerd :
  préparent ces fichiers avant le démarrage du runtime ;
- `matrix-core/ct/install-element-boot.sh` : installation explicite sur le CT,
  sans redémarrer containerd ;
- une synchronisation `apply-to-ct.sh` par overlay, sans nettoyage destructif
  des répertoires runtime non versionnés.

La réparation du 2026-10-26 a conservé l'image personnalisée
`localhost/matrix-element-web-audit:88688a4c0605` et les PIDs de Tuwunel,
de l'archive et du proxy. Elle n'a pas restauré/modifié les données métier.
Le nettoyage historique est une cause possible du dossier manquant, pas une
attribution prouvée. L'absence de config empêche le démarrage après reboot.

Contrôles read-only :

```bash
tailscale ssh root@larkspur 'systemctl is-enabled matrix-element-config.service containerd tailscaled; systemctl is-active matrix-element-config.service containerd tailscaled'
curl -fsS https://host.tailnet.example/ >/dev/null
curl -fsS https://host.tailnet.example/_matrix/client/versions >/dev/null
```

Si le backend local fonctionne mais pas le VIP, republier uniquement via le
flux déclaré, après autorisation :

```bash
just ts-service-add matrix root@larkspur 8443 tag:newmachine https-insecure
```

Ne pas utiliser le full `up` pour réparer uniquement Element : il recrée d'autres
conteneurs et n'est pas nécessaire à cette intervention. Retirer le drop-in
`/etc/systemd/system/containerd.service.d/element-config.conf` et désactiver
`matrix-element-config.service` permet de revenir au démarrage antérieur, sans
suppression de données ; cette régression n'est pas appliquée automatiquement.

## Proxmox lifecycle policy

Larkspur uses `onboot: true` and `protection: true` because it hosts the Matrix core required by Bellflower, Fuchsia and Carnation. The dependent bridge CTs may boot in any Proxmox order and must retry until this core is healthy. Lifecycle convergence changes no service or container process.

## Index des messages bridgés

Le workload `services/message-index/` tourne sur ce CT via `matrix-message-index.timer`
(toutes les 5 minutes, service oneshot). Il lit uniquement l'API Client-Server locale avec le
compte non-admin `@archivist` et écrit `/opt/matrix/matrix-core/data/message-index/index.db`.
Cette base est dérivée et volontairement hors sauvegarde Restic : après restauration, réenregistrer
la session puis reconstruire depuis `~/code/matrix/matrix-core` :

```bash
op read op://Personal/matrix-archivist/password | TS_IP=larkspur just archivist-register
TS_IP=larkspur just message-index-install
TS_IP=larkspur just message-index-run --full
```

Contrôle read-only :

```bash
tailscale ssh root@larkspur 'systemctl is-active matrix-message-index.timer; journalctl -u matrix-message-index -n 3 -o cat --no-pager'
```

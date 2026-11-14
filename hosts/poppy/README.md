# poppy - Proxmox Backup Server (hors NixOS)

## Statut

`poppy` est **hors service** depuis la panne matérielle du node.

`poppy` n'est **pas** un hôte NixOS et n'est **pas** piloté par `nixos-rebuild`.

Ce dossier reste la source historique pour documenter la reprise vers `daisy` et l'ancien fonctionnement PBS :
- documentation système et réseau,
- scripts d'exploitation,
- templates de configuration,
- runbooks.

## Portee

- Ce dépôt est la **source historique** de `poppy` (SoT sur Marigold).
- Ce dépôt **déploie** la configuration applicative/ops de `poppy` via `just poppy-apply`.
- Les secrets ne sont pas commités en clair (SOPS).

## État de reprise

- Inventaire de reprise : `hosts/poppy/docs/recovery-to-daisy-inventory.md`.
- Cible applicative : `daisy`, avec CT LXC dédiés et légers.
- Aucun PBS de remplacement n'est prévu ; `muscari` reste un node Proxmox VE.
- Le storage cluster `pbs-poppy`, son job all-VM et les services Tailscale actifs vers Poppy ont été retirés.
- L'ancien montage macOS `poppy:/srv/storage` sous `~/poppy-storage` doit être retiré de l'état live de Marigold. La recette autofs générique reste versionnée dans `ops/macos/autofs-nfs-mount/` pour le retrait et pour un futur stockage similaire.
- La reprise repose sur les backups applicatifs, Restic hors site et les reconstructions déclaratives.

## Identite machine (etat historique releve)

- Hostname: `poppy`
- FQDN local: `poppy.local`
- Role: `Proxmox Backup Server` (backup central)
- Version PBS package: `proxmox-backup-server 4.1.6-1`
- Version runtime relevee: `4.1.0`
- OS base: `Debian GNU/Linux 13 (trixie)`
- Kernel: `6.17.2-1-pve`
- Tailscale IPv4: `192.0.2.20`
- Tailscale DNS: `host.tailnet.example`

## ISO PBS

- ISO PBS precise: **a confirmer manuellement** (non retrouvee de facon fiable dans les logs presentes).
- Indice technique: stack en `PBS 4.1.x` sur Debian 13.
- Cible documentaire v1: noter explicitement le nom exact du media utilise (ex: `proxmox-backup-server_4.1-*.iso`) des que retrouve.

## Arborescence

- `hosts/poppy/scripts/`: scripts exploités sur le nœud.
- `hosts/poppy/rclone/`: templates de conf `rclone` sans secrets.
- `hosts/poppy/cron/`: exemples de scheduling (cron/systemd).
- `hosts/poppy/runbook.md`: procédures d'exploitation et incident.
- `hosts/poppy/inventory.yaml`: métadonnées hôte (inventaire local).
- `hosts/poppy/apps/README.md`: inventaire déclaratif des applications sous `/root/apps`.
- `hosts/poppy/AGENTS.md`: guide opératoire déployé aussi sur `/root/AGENTS.md`.

## Audit technique (2026-04-13)

- Arborescence applicative détectée: `/root/apps` (et non `/apps`)
- Apps gérées: `memos`, `inspiration`, `twenty`, `imagia`
- Script de sync PBS actif: `/root/sync-capsule.sh`
- Scheduling sync PBS: cron root `0 4 * * *`
- Scheduling backup memos: systemd `memos-backup.timer` (05:30)

### Monitoring status

- Audit initial: `node-exporter` absent, endpoint `9100` KO.
- Correctif appliqué: installation du paquet Debian `prometheus-node-exporter`.
- Etat courant: service actif + endpoint `http://127.0.0.1:9100/metrics` OK.
- Côté `myosotis`: target `http://poppy:9100/metrics` détectée et scrape actif.

## Stockage PBS (etat actuel)

- Datastore PBS: `capsule`
- Path datastore: `/backup-disk`
- Montages: `/backup-disk` est actuellement un dossier sur la racine `/` (pas un volume monte separement)
- Fichier source: `/etc/proxmox-backup/datastore.cfg`

## Flux fonctionnel (PBS -> Google Drive)

1. Les sauvegardes PBS sont ecrites localement dans `/backup-disk` (index VM + `.chunks`).
2. Un job cron root lance chaque jour a `04:00` le script `/root/sync-capsule.sh`.
3. Le script execute: `rclone sync /backup-disk "gdrive_capsule:proxmox" ...`
4. La remote `gdrive_capsule` est scopee vers le dossier Drive:
   - `root_folder_id = 1q9urpon7tZUSdeO1UfW3kIM8feURFIYe`
5. Resultat:
   - Le contenu arrive sous `<folder_id>/proxmox/` et non a la racine globale du Drive.
6. Logs:
   - sortie job/script: `/var/log/rclone-sync.log`

## Mode rebuild-ready

`poppy` n'est pas reconstructible par `nixos-rebuild`, mais ce depot doit permettre un rebuild operationnel sans connaissance implicite.

### Ce qui est source de verite ici

- Identite et role de l'hote: ce README + `hosts/poppy/inventory.yaml`.
- Inventaire applicatif: `hosts/poppy/apps/README.md` et `hosts/poppy/inventory.yaml`.
- Scripts et units deployes: `hosts/poppy/scripts/`, `hosts/poppy/systemd/`, `hosts/poppy/bootstrap/apply-remote.sh`.
- Orchestration depuis Marigold: `scripts/poppy/apply-from-magnolia.sh` via `just poppy-apply`.
- Runbooks incident/restore: `hosts/poppy/runbook.md`, `hosts/poppy/BREAK_GLASS.md`, `hosts/poppy/URGENT_RESTORE.md`.
- Secrets: `hosts/poppy/secrets/poppy.yaml` via SOPS (jamais en clair dans git).

### Prerequis avant reinstall

1. Confirmer le media PBS exact. Etat actuel connu: PBS `4.1.x` sur Debian 13, ISO precise encore a renseigner.
2. Avoir acces SSH/Tailscale a la nouvelle machine sous le nom `poppy`.
3. Avoir acces SOPS/age pour dechiffrer `hosts/poppy/secrets/poppy.yaml` et `secrets/common.yaml`.
4. Avoir les donnees restaurables:
   - PBS datastore `capsule` / `/backup-disk` depuis Drive si necessaire;
   - repos Restic applicatifs (`garage`, `memos`, `inspiration`, `imagia`, `twenty`);
   - config rclone `gdrive_capsule` issue des secrets/templates.

### Procedure cold-start rapide

Depuis Marigold, apres installation PBS/Debian minimale et acces SSH root fonctionnel:

```bash
cd ~/infra
git pull --ff-only
just poppy-dry-run
just poppy-apply
./scripts/poppy/check.sh
```

La recette complete de validation finale est dans `hosts/poppy/runbook.md`, section `Validation finale rebuild-ready`.

Ce flux:
- deploie les scripts et units systemd versionnes;
- regenere les fichiers `.env` depuis SOPS;
- converge Garage, apps Podman, timers Restic, node exporter et checks de drift;
- garde des backups locaux sous `/root/.bak/` avant remplacement de fichiers.

### Verification minimale apres rebuild

```bash
ssh poppy 'proxmox-backup-manager datastore list'
ssh poppy 'systemctl is-active garage.service memos.service inspiration.service imagia.service twenty.service'
ssh poppy 'systemctl is-active prometheus-node-exporter'
./scripts/poppy/check.sh
```

Puis verifier les URLs publiques critiques:

```bash
curl -I https://host.tailnet.example/
curl -I https://host.tailnet.example/
curl -I https://host.tailnet.example/
curl -I https://host.tailnet.example/
curl -I https://host.tailnet.example/  # HTTP 403 Garage attendu sans credentials
```

### Limites connues

- L'ISO PBS exacte reste a confirmer et doit etre ajoutee des qu'elle est identifiee.
- Le runtime applicatif est encore sous `/root/apps`; la migration hors `/root` est suivie par l'issue #65.
- La recette end-to-end finale monitoring + backup + reinstall est documentee dans `hosts/poppy/runbook.md`.

## Fichiers de reference versionnes ici

- Script sync: `hosts/poppy/scripts/sync-capsule.sh`
- Template rclone: `hosts/poppy/rclone/rclone.conf.example`
- Planning cron: `hosts/poppy/cron/root.crontab.example`

## Staging de deploiement

- staging distant: `/var/lib/poppy-deploy/`
- legacy backups: `/root/.bak/`

## A completer (prochaines taches)

- confirmer le nom exact de l'ISO PBS utilisee a l'installation,
- migration future hors `/root` (issue #65) avec rollback documenté.

# Daisy runbook

`daisy` est le node Proxmox VE applicatif principal, destiné aux CT LXC légers pour les nouveaux services et pour la reconstruction des workloads ex-`poppy`.

## Vérification rapide

Depuis le repo `infra` :

```bash
just daisy-check
```

Équivalent manuel :

```bash
ssh root@daisy 'hostname; pveversion; pvesm status; zpool status rpool'
```

Validation attendue :

- hostname `daisy` ;
- PVE 9.x répond ;
- `local-zfs` est `active` ;
- pool `rpool` est `ONLINE` ;
- aucun storage PBS mort ou attendu ne doit apparaître ; `pbs-poppy` a été retiré sans remplacement ;
- `prometheus-node-exporter` est `active` et écoute sur `:9100`.

## Monitoring reproductible

`daisy` doit exposer `node_exporter` et être inscrit dans la politique de scrape propriétaire de Myosotis : `hosts/myosotis/monitoring-targets.nix`.

Depuis le repo `infra` :

```bash
just daisy-bootstrap-monitoring
```

Équivalent manuel sur `daisy` :

```bash
apt-get update
apt-get install -y prometheus-node-exporter
systemctl enable --now prometheus-node-exporter
```

Vérifier :

```bash
systemctl is-active prometheus-node-exporter
ss -ltnp | grep :9100
curl -fsS http://127.0.0.1:9100/metrics | head
```

### Supervision Anemone

Daisy inspecte CT 132 chaque minute sans exposer un nouvel endpoint dans le conteneur. Le collecteur textfile publie la RSS du PID 1, l'état et les redémarrages du canal Telegram, ainsi que les mémoires courante et maximale du service.

```bash
just daisy-anemone-health-metrics
# mutation séparément approuvée :
just daisy-anemone-health-metrics apply daisy
```

Validation sur Daisy :

```bash
systemctl status daisy-anemone-health-metrics.timer --no-pager
grep '^anemone_' /var/lib/prometheus/node-exporter/anemone_health.prom
```

Myosotis alerte si PID 1 dépasse 256 Mio pendant cinq minutes, si Telegram redémarre plus de deux fois en trente minutes, si le service devient inactif ou si la collecte vieillit de plus de trois minutes.

## Maintenance noyau pour l'incident OOM Anemone

Le noyau `6.17.2-1-pve` observé le 24 septembre 2026 précède le correctif Linux [`4a403d7`](https://github.com/torvalds/linux/commit/4a403d7aa9074f527f064ef0806aaab38d14b07c). Le paquet signé et revu est déclaré dans `hosts/daisy/config/anemone-oom-kernel.conf`. La série Linux 7.0 contient ce correctif depuis `v7.0-rc2`; le métapaquet officiel `proxmox-default-kernel` 2.1.0 sélectionne cette série sur PVE 9.

Préparer la maintenance sans mutation :

```bash
just daisy-anemone-oom-kernel
```

Avant tout staging :

1. vérifier `zpool status -x rpool`, `pvesm status` et `systemctl --failed` ;
2. inventorier les invités actifs avec `qm list` et `pct list` ;
3. vérifier les dernières sauvegardes, notamment `just anemone-backup-check` ;
4. confirmer que le paquet/version de `anemone-oom-kernel.conf` est toujours présent dans le dépôt Proxmox signé ;
5. obtenir une approbation explicite pour le staging, puis une seconde pour le redémarrage de Daisy.

Staging approuvé :

```bash
just daisy-anemone-oom-kernel apply DAISY-ANEMONE-OOM-KERNEL-STAGE
```

Cette commande installe uniquement le paquet signé déclaré, vérifie sa version, le sélectionne avec `proxmox-boot-tool kernel pin … --next-boot`, puis s'arrête. Elle **ne redémarre jamais Daisy**. Pour annuler avant redémarrage :

```bash
just daisy-anemone-oom-kernel rollback DAISY-ANEMONE-OOM-KERNEL-ROLLBACK
```

Pendant la fenêtre de maintenance approuvée, arrêter proprement les invités qui ne tolèrent pas l'arrêt hôte, puis utiliser la procédure Proxmox normale pour redémarrer Daisy. Après retour :

```bash
just daisy-anemone-oom-kernel-check
just daisy-check
just anemone-check
ssh root@daisy 'qm list; pct list; zpool status -x rpool; systemctl --failed'
```

Vérifier également les autres workloads actifs et les métriques Anemone. En cas de régression matérielle ou ZFS, sélectionner temporairement l'ancien noyau depuis le menu de boot ou avec `proxmox-boot-tool kernel pin <ancienne-version> --next-boot`, conformément à la documentation Proxmox. Retirer tout pin permanent dès que possible afin de conserver les correctifs de sécurité courants.

Références officielles : [Proxmox Host System Administration — kernel boot selection](https://pve.proxmox.com/pve-docs/chapter-sysadmin.html#sysboot_proxmox_kernel), [systemd #37939](https://github.com/systemd/systemd/issues/37939).

## Accès Proxmox

URL directe :

```text
https://host.tailnet.example:8006
```

L'UI Proxmox directe peut afficher un avertissement de certificat autosigné. Ne pas activer Tailscale Funnel pour cette UI d'administration.

## Golden path app CT

Voir `docs/daisy/app-ct-golden-path.md`.

Afficher l'index canonique dérivé des inventaires enfants :

```bash
just daisy-guest-index
just daisy-guest-index tsv
```

Ne jamais ajouter une table app→host manuelle : un couple incohérent ou un doublon doit échouer avant toute connexion distante.

Planifier puis créer un scaffold host-centric local :

```bash
just lxc-host-scaffold <host> <app> <ctid> daisy <port>
just lxc-host-scaffold <host> <app> <ctid> daisy <port> apply
```

Pour une déclaration Daisy existante, utiliser `service=empty`, puis planifier le move local :

```bash
just lxc-host-scaffold <host> <app> <ctid> daisy <port> apply empty
just lxc-host-migrate-daisy-app <host> <app>
```

La commande historique est désormais un alias vers le scaffold host-centric et ne recrée jamais `hosts/daisy/apps/<app>` :

```bash
just daisy-app-new <app> <port> <host> <ctid>
just daisy-app-new <app> <port> <host> <ctid> apply
```

La forme à deux arguments affiche seulement la marche à suivre.

Valider une déclaration :

```bash
just daisy-app-check <app>
```

Planifier une sync vers un CT existant :

```bash
just daisy-app-apply <app>
```

Appliquer explicitement vers un CT existant :

```bash
just daisy-app-apply <app> <ct-host> apply
```

Cette sync ne doit porter que les fichiers déclaratifs du repo. Le helper préserve `.env`, les répertoires de données persistantes courants (`appdata/`, `data/`, etc.) et les fichiers restic distants.

Redéployer une app Node native Daisy depuis son `release.conf` déclaré :

```bash
just daisy-native-node-deploy <app> <ct-host>
just daisy-native-node-deploy <app> <ct-host> apply
```

Le helper valide le propriétaire depuis l'index puis résout `hosts/<ct-host>/services/<app>/release.conf`, clone le repo source au commit exact, préserve `.env` et les chemins persistants du CT, installe les dépendances, build, applique les units systemd, redémarre et exécute `check.sh`. Il couvre notamment `documents/lily`, `inspiration/zinnia` et `imagia/dahlia`.

Préparer une publication Tailscale en dry-run :

```bash
just daisy-service-add <service> <ct-host> <port>
```

Appliquer uniquement après smoke test :

```bash
just daisy-service-add <service> <ct-host> <port> apply
```

## Politique workloads

- Utiliser des CT LXC dédiés et légers par app/service important.
- Préférer `process-compose` à l'intérieur des CT quand c'est suffisant.
- Utiliser Podman/nerdctl seulement si le service l'exige ou si c'est déjà déclaré.
- Ne pas installer d'app directement sur l'hôte PVE.
- Garder les limites basses par défaut : 1 vCPU, 512MB-1GB RAM pour petits services, disque ajusté au besoin.

## Services restaurés

| App | CTID | CT hostname | Tailscale node | Tailnet service | Status |
| --- | ---: | --- | --- | --- | --- |
| Garage / S3 | 120 | `lotus` | `lotus` | `https://host.tailnet.example/` | running |
| Memos | 121 | `violet` | `violet` | `https://host.tailnet.example/` | running |
| Inspiration | 122 | `zinnia` | `zinnia` | `https://host.tailnet.example/` | running |
| Imagia | 123 | `dahlia` | `dahlia` | `https://host.tailnet.example/` | running |
| Brand | 124 | `peony` | `peony` | `https://host.tailnet.example/` | running |
| Dashboard | 125 | `freesia` | `freesia` | `https://host.tailnet.example/` | running |
| Twenty | 126 | `gardenia` | `gardenia` | `https://host.tailnet.example/` | intentionally stopped |
| OSS Observatory | 127 | `cosmos` | `cosmos` | `https://host.tailnet.example/` | running |
| Content | 128 | `azalea` | `azalea` | `https://host.tailnet.example/` | running |
| Documents | 129 | `lily` | `lily` | `https://host.tailnet.example/` | running |
| Gitea large runner | 130 | `tulip` | `tulip` | n/a | running |
| Calendar worker | 131 | `primrose` | `primrose` | none | running |

Les CTs utilisent des noms de fleurs (`lotus`, `violet`, `zinnia`, `dahlia`, `peony`, `freesia`, `gardenia`, `cosmos`, `azalea`, `lily`) ; les noms applicatifs restent portés par les services Tailscale (`svc:s3`, `svc:memos`, `svc:inspiration`, `svc:imagia`, `svc:brand`, `svc:dashboard`, `svc:twenty`, `svc:oss`, `svc:content`, `svc:documents`).

## Garage

Garage est le premier service restauré depuis `poppy`. Sa déclaration canonique appartient désormais à `hosts/lotus/services/garage/` et ce chapitre reste un index opérationnel de compatibilité.

- CTID : `120`
- CT hostname : `lotus`
- Runtime : Podman dans le CT, exception stockage fondationnelle documentée dans `docs/daisy/containerized-runtime-exceptions.md`
- Data : `/opt/daisy-apps/garage/data`
- Restic repo : `rclone:gdrive_capsule:garage`

Commandes :

```bash
just daisy-garage-bootstrap              # dry-run
just daisy-garage-bootstrap apply
just daisy-garage-render-secrets         # dry-run, aucun déchiffrement
just daisy-garage-render-secrets apply
just daisy-garage-restore        # dry-run
just daisy-garage-restore apply  # restaure/écrase les données Garage dans le CT
just daisy-garage-check
```

État validé : `garage.service` actif, bucket list OK, snapshot restic `e8af85ac` restauré.

Tailscale : `svc:s3` est basculé vers le CT `lotus`; `svc:garage` est retiré car redondant. Les endpoints website tailnet `svc:brand-assets` et `svc:j12z-assets` restent sur le port Garage `3902` pour la sélection native des buckets par hostname. Voir `docs/daisy/garage-endpoint-policy.md` pour distinguer API S3, lecture tailnet et origine Internet.

Validation externe attendue :

```bash
curl -s -o /dev/null -w 'http=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
```

`http=403 verify=0` est OK pour une requête S3 racine non authentifiée.

## Memos

Memos est restauré depuis `poppy` dans un CT dédié.

- CTID : `121`
- CT hostname : `violet`
- Tailscale node : `violet`
- Runtime : Podman dans le CT
- Data : `/opt/daisy-apps/memos/data`
- Restic repo : `rclone:gdrive_capsule:memos`
- Snapshot restauré : `e4566f3f`

Commandes de validation :

```bash
just daisy-app-check memos violet
curl -s -o /dev/null -w 'http=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
```

Résultat attendu : `http=200 verify=0`.

## Tailscale DNS preflight for asset apps

Les apps qui dépendent de Garage via `host.tailnet.example` utilisent le helper partagé `/opt/daisy-apps/_shared/wait-tailscale-dns.sh`. Le helper attend la résolution MagicDNS et redémarre une seule fois le `tailscaled` local du CT si `/etc/resolv.conf` est resté sur le DNS LAN après reboot/déploiement. Il ne fait ni reset ni re-auth Tailscale.

Services concernés : Inspiration, Imagia et Brand.

## Inspiration

Inspiration est restauré depuis `poppy` dans un CT dédié.

- CTID : `122`
- CT hostname : `zinnia`
- Tailscale node : `zinnia`
- Runtime : Node.js natif sous systemd
- Source : `inspiration` commit `3e86fed40cc35743707d83c8fe1088e914a481fc`
- Chemin runtime : `/opt/daisy-apps/inspiration/app`
- Data : `/opt/daisy-apps/inspiration`
- Restic repo : `rclone:gdrive_capsule:inspiration`
- Snapshot restauré : `e99e4ced`
- Podman/Buildah/crun : purgés de `zinnia`

Commandes de validation :

```bash
just daisy-app-check inspiration zinnia
curl -s -o /dev/null -w 'http=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
```

Résultat attendu : `http=200 verify=0`.

## Imagia

Imagia est restauré depuis `poppy` dans un CT dédié.

- CTID : `123`
- CT hostname : `dahlia`
- Tailscale node : `dahlia`
- Runtime : Node.js natif sous systemd
- Source : `imagia` commit `072fa908fd9f29523ea84b3a03ddbc09be2283ab`
- Chemin runtime : `/opt/daisy-apps/imagia/app`
- Data : `/opt/daisy-apps/imagia/.local`
- Restic repo : `rclone:gdrive_capsule:imagia`
- Snapshot restauré : `9bfb269d`
- Podman/Buildah/crun : purgés de `dahlia`

Commandes de validation :

```bash
just daisy-app-check imagia dahlia
curl -s -o /dev/null -w 'http=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
```

Résultat attendu : `http=200 verify=0`.

## Brand

Brand est restauré depuis `poppy` dans un CT dédié.

- CTID : `124`
- CT hostname : `peony`
- Tailscale node : `peony`
- Runtime : Node.js natif + binaire PocketBase natif
- Source : `brand` commit `828af0e2a12f040f3f22663da08f10eecdc0f108`
- Runtime path : `/opt/daisy-apps/brand/app`
- Data : `/opt/daisy-apps/brand`
- Restic repo : `rclone:gdrive_capsule:brand`
- Snapshot restauré : `aa12edfe`

Commandes de validation :

```bash
just daisy-app-check brand peony
just daisy-app-restic-status brand peony
ssh root@peony 'systemctl is-active brand-pocketbase.service brand.service; command -v podman || true'
curl -s -o /dev/null -w 'http=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
```

Résultat attendu : `http=200 verify=0`.

## Dashboard

Dashboard est restauré depuis `poppy` dans un CT dédié. Sa déclaration canonique appartient à `hosts/freesia/services/dashboard/`.

#509 a évalué Homarr et conserve ce runtime comme exception containerisée explicite : la documentation officielle Homarr recommande Docker/Compose, et les artefacts tarball demanderaient de reconstruire localement l'orchestration de l'entrypoint conteneur.

- CTID : `125`
- CT hostname : `freesia`
- Tailscale node : `freesia`
- Runtime : Podman dans le CT, exception Homarr isolée
- Image : `ghcr.io/homarr-labs/homarr:v1.70.0@sha256:ff8b6a48b8efb81f485a20142fb4952c1a983a85f4664b29403b103dfd2f5608`
- Rollback image : `host.tailnet.example/jeremiealcaraz/dashboard:v0.1.6@sha256:82182bcb5b1de5384a67e227b9427ddd1fa73747ee1ee7ffe69b04a7e0644817`
- Data : `/opt/daisy-apps/dashboard/appdata`
- Restic repo : `rclone:gdrive_capsule:dashboard`
- Snapshot restauré : `229491a2`
- Snapshot pré-upgrade #525 : `c225aebb`
- Source image déclarative : `/opt/daisy-apps/dashboard/release.conf`; ne pas remettre `DASHBOARD_IMAGE` dans `/opt/daisy-apps/dashboard/.env`

Commandes de validation :

```bash
just daisy-app-check dashboard freesia
curl -s -o /dev/null -w 'http=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
ssh root@freesia "podman ps --format '{{.Names}} {{.Image}}'"
```

Résultat attendu : `http=200` ou `http=307`, `verify=0`.

## Twenty

Twenty est restauré depuis `poppy` dans un CT dédié. Sa déclaration canonique appartient à `hosts/gardenia/services/twenty/` et son état désiré actuel est `stopped`.

#511 conserve Twenty comme migration dédiée à part : le stack combine Postgres, Redis, serveur/worker, volumes persistants et backup transactionnel. Ne pas le traiter comme un simple cleanup Podman.

- CTID : `126`
- CT hostname : `gardenia`
- Tailscale node : `gardenia`
- Runtime : Podman Compose dans le CT, migration native différée
- Data : volumes Podman sous `/var/lib/containers/storage/volumes`
- Restic repo : `rclone:gdrive_capsule:twenty`
- Snapshot restauré : `94a13f1f`

Validation normale, sans démarrer le CT :

```bash
just host-provision gardenia check
just host-check gardenia
```

Ne pas exécuter le check applicatif distant ou le `curl` public tant que CT126 est volontairement arrêté. Une reprise de Twenty nécessite une approbation opérationnelle distincte et le runbook `hosts/gardenia/runbook.md`.

## OSS Observatory

OSS Observatory UI est restauré depuis `poppy` dans un CT dédié.

- CTID : `127`
- CT hostname : `cosmos`
- Tailscale node : `cosmos`
- Runtime : UI Node.js natif + PocketBase natif ; ops bridge Node.js natif
- Source : `oss-observatory` commit `0f875cce44a50edc279742626a35621b9b66838a`
- Runtime path : `/opt/daisy-apps/oss/app`
- Data : `/opt/daisy-apps/oss/data`
- Podman/Buildah/crun : purgés de `cosmos` par #527
- Restic repo : `rclone:gdrive_capsule:oss`
- Snapshot restauré : `b5518d8c`

`svc:oss` et `svc:oss-ops` sont restaurés. `svc:oss-ops` n'utilise pas l'ancien sidecar Podman : l'ancien montage du socket Tailscale et de `/root/.ssh` dans Podman a déclenché un blocage kernel/crun sur Daisy et ne doit pas être relancé tel quel. Depuis #527, l'UI et l'ops bridge sont tous les deux des services Node.js natifs dans le CT `cosmos`; l'ops bridge utilise Tailscale SSH local au CT.

Commandes de validation :

```bash
just daisy-app-check oss cosmos
curl -s -o /dev/null -w 'http=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
curl -s -o /dev/null -w 'ops=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/health
curl -s https://host.tailnet.example/aster/status | jq '.ok, .status'
```

Résultat attendu : `http=200 verify=0`, `ops=200 verify=0`, et `/aster/status` retourne `ok: true`.

## Content

Content est restauré depuis `poppy` dans un CT dédié.

- CTID : `128`
- CT hostname : `azalea`
- Tailscale node : `azalea`
- Runtime : KiwiFS natif (`linux/amd64`) + systemd ; `content-proxy.service` a été retiré, KiwiFS expose directement `127.0.0.1:3011`
- Source KiwiFS : `j12zcontent@ce7530ac3c7654550e00f8024b196bc0ade18908` / `j12zcontent-ce7530a`
- Binaire SHA-256 : `b936f8acc33e15bf3d57a1ae29599e2a7279ddbfa6202e30ae4351ca784decc2`
- Podman/Buildah/crun : purgés de `azalea` par #528
- Service public : `svc:content` / `https://host.tailnet.example/`
- Data : `/opt/daisy-apps/content`
- Canonical checkout : `/opt/daisy-apps/content/knowledge`
- Published serve root : `/opt/daisy-apps/content/serve-root`
- Published head : `ce7530ac3c76`
- Restic repo : `rclone:gdrive_capsule:content`

`content-publish.timer` pull `j12zcontent`, lance `just validate`, puis reconstruit `serve-root` toutes les 10 minutes. Les scripts de publish/status préflightent MagicDNS pour `host.tailnet.example` et `host.tailnet.example` via `/opt/daisy-apps/_shared/wait-tailscale-dns.sh`; ce helper peut uniquement redémarrer le `tailscaled` local une fois si la résolution est stale. #528 a aussi assoupli la liste des chemins éditoriaux requis pour suivre la structure actuelle du repo source plutôt que l'ancienne taxonomie fixe.

Commandes de validation :

```bash
just daisy-content-native-deploy azalea
just daisy-app-check content azalea
ssh root@azalea '/opt/daisy-apps/content/scripts/content-publish-status.sh'
curl -s -o /dev/null -w 'root=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
curl -s -o /dev/null -w 'tree=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/api/kiwi/tree
```

Résultat attendu : `root=200 verify=0`, `tree=200 verify=0`, et `content-publish-status` retourne `ok: true`.

## Documents

Documents Generator est restauré depuis `poppy` dans un CT dédié.

- CTID : `129`
- CT hostname : `lily`
- Tailscale node : `lily`
- Service public : `svc:documents` / `https://host.tailnet.example/`
- Data : `/opt/daisy-apps/documents/generated`
- Contrat persistant : un dossier par artefact avec `document.pdf`, `metadata.json` et éventuellement `cover.png`
- Restic repo : `rclone:gdrive_capsule:documents`
- Runtime : Node.js natif sous systemd
- Source : `documents-generator` commit `335a4d6c2bc9c3ce0a62523ac8825d6d0402eb28`
- Chemin runtime : `/opt/daisy-apps/documents/app`
- Runtime réseau : proxy local `127.0.0.1:3013 -> 127.0.0.1:3006`
- Playwright browsers : `/opt/daisy-apps/documents/ms-playwright`
- Podman/Buildah/crun : purgés de `lily`

#498 a remplacé l'image locale temporaire par une image registry corrigée. #506 a ensuite migré `lily` vers un runtime Node.js natif et supprimé le runtime conteneur de ce CT.

Commandes de validation :

```bash
just daisy-app-check documents lily
curl -s -o /dev/null -w 'root=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
curl -s -o /dev/null -w 'health=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/api/health
```

Résultat attendu : `root=200 verify=0`, `health=200 verify=0`. Le check compare également le nombre d'artefacts retourné par `/api/generated` avec les fichiers `metadata.json` persistés.

Un snapshot Documents de `0 B` est valide uniquement lorsque `/api/generated` retourne zéro artefact et que le répertoire persistant ne contient aucun `metadata.json`. Cela signifie qu'aucun document n'a encore été généré, pas que le timer a manqué son exécution.

Validation #573 : le snapshot `de98383e` a sauvegardé un canari non sensible depuis le chemin canonique, puis l'a restauré vers `/tmp` avec un SHA-256 identique. Le canari source et la restauration temporaire ont été supprimés sans arrêter Documents.

## Gitea large runner

`tulip` est le CT dédié au runner Gitea high-capacity.

- CTID : `130`
- CT hostname : `tulip`
- Tailscale node : `tulip`
- Runner name : `daisy-large-runner`
- Workflow label : `large-runner`
- Mode retenu : `act_runner` binaire natif en `host` executor dans le CT
- Capacité : `1`
- CT cap : `12 GiB` RAM, swap faible
- Preflight : minimum `6 GiB` disponible avant démarrage
- Podman : retiré de `tulip` après validation
- Buildah : disponible pour futurs workflows image en mode natif/chroot si nécessaire
- Smoke validé : Gitea Actions run `4489`, job `smoke`, runner `daisy-large-runner`

Important : ne pas relancer `act_runner` containerisé via Podman/Docker dans ce CT. Le test initial a reproduit le symptôme dangereux `crun` D-state / RCU stall côté `daisy`. Utiliser uniquement le service natif versionné sous `hosts/tulip/services/gitea-large-runner/`.

Validation :

```bash
ssh root@tulip 'systemctl status gitea-large-runner.service --no-pager -l'
ssh root@tulip 'journalctl -u gitea-large-runner.service -n 120 --no-pager'
ssh root@tulip '/root/runners/gitea-large-runner/check-memory-available.sh'
ssh root@tulip 'command -v podman || echo podman_absent'
```

## Calendar worker

`cal-worker` remplace le workflow n8n désactivé `BGYXTssGDB8rHpFW` pour créer ou déplacer un bloc `😎 Decompress` après les événements Google Meet, puis supprimer ce bloc marqué lorsque le Meet source est supprimé.

- CTID : `131`
- CT hostname : `primrose`
- Tailscale node : `primrose`
- Runtime : binaire Go natif statique sous systemd
- Service : `cal-worker.service`
- État : `/var/lib/cal-worker/cal-worker.sqlite3`
- Secrets : `/etc/cal-worker/cal-worker.env`, rendus depuis `hosts/daisy/secrets/daisy.yaml`
- Réseau : aucun port public et aucun service `svc:*`; accès sortant Google Calendar uniquement
- Docker/Podman/nerdctl : absents

Déploiement et vérification :

```bash
just daisy-cal-worker-deploy primrose
just daisy-cal-worker-secrets primrose false
just daisy-cal-worker-deploy primrose apply
just daisy-cal-worker-secrets primrose false apply
just daisy-app-check cal-worker primrose
```

Après la baseline sans écriture :

```bash
just daisy-cal-worker-secrets primrose true apply
just daisy-app-check cal-worker primrose
```

Rollback immédiat :

```bash
ssh root@primrose 'systemctl disable --now cal-worker.service'
```

Ne jamais réactiver n8n pendant que le writer Go est actif. La base SQLite est reconstructible avec une baseline scenario-disabled ; le helper `prepare-backup-source.sh` produit aussi une copie SQLite cohérente pour snapshot manuel ou future intégration Restic.

## Backups restic des CT applicatifs

Les apps restaurées depuis `poppy` ont des timers restic dédiés dans leurs CTs. Les snapshots sont écrits dans les repos `rclone:gdrive_capsule:<app>` existants, avec le hostname fleur du CT pour distinguer les nouveaux backups Daisy des anciens snapshots `poppy`.

| App | CT | Timer | Schedule UTC | Source | Repo | Snapshot host |
| --- | --- | --- | --- | --- | --- | --- |
| Garage | `lotus` | `garage-restic-backup.timer` | `01:20` + jitter | `/opt/daisy-apps/garage/data` | `rclone:gdrive_capsule:garage` | `lotus` |
| Memos | `violet` | `memos-restic-backup.timer` | `02:00` + jitter | `/opt/daisy-apps/memos/data` | `rclone:gdrive_capsule:memos` | `violet` |
| Inspiration | `zinnia` | `inspiration-restic-backup.timer` | `02:50` + jitter | `/opt/daisy-apps/inspiration` | `rclone:gdrive_capsule:inspiration` | `zinnia` |
| Imagia | `dahlia` | `imagia-restic-backup.timer` | `03:05` + jitter | `/opt/daisy-apps/imagia/.local` | `rclone:gdrive_capsule:imagia` | `dahlia` |
| Brand | `peony` | `brand-restic-backup.timer` | `03:15` + jitter | `/opt/daisy-apps/brand` | `rclone:gdrive_capsule:brand` | `peony` |
| Dashboard | `freesia` | `dashboard-restic-backup.timer` | `03:20` + jitter | `/opt/daisy-apps/dashboard/appdata` | `rclone:gdrive_capsule:dashboard` | `freesia` |
| Twenty | `gardenia` | `twenty-restic-backup.timer` | `03:30` + jitter | `/opt/daisy-apps/twenty/backup-source` | `rclone:gdrive_capsule:twenty` | `gardenia` |
| OSS Observatory | `cosmos` | `oss-restic-backup.timer` | `03:40` + jitter | `/opt/daisy-apps/oss/data` | `rclone:gdrive_capsule:oss` | `cosmos` |
| Content | `azalea` | `content-restic-backup.timer` | `03:50` + jitter | `/opt/daisy-apps/content/backup-source` | `rclone:gdrive_capsule:content` | `azalea` |
| Documents | `lily` | `documents-restic-backup.timer` | `04:00` + jitter | `/opt/daisy-apps/documents/generated` | `rclone:gdrive_capsule:documents` | `lily` |

Pour Documents, un backup vide est cohérent tant qu'aucun artefact n'existe. Vérifier conjointement `just daisy-app-check documents lily` et la taille du dernier snapshot avant de conclure à un échec.

Le statut de ces timers est exposé à Myosotis par le collecteur `daisy-backup-status-metrics.timer` installé sur l'hôte `daisy`. Son inventaire `/etc/daisy/backup-inventory.tsv` est installé depuis l'artefact généré `hosts/daisy/generated/backup-inventory.tsv`, dérivé des inventaires first-class et de leurs `backup/config.yaml`; aucune table CT/app n'est maintenue dans le collecteur. Il interroge les CTs localement avec `lxc-attach`, écrit `/var/lib/prometheus/node-exporter/daisy_backup_status.prom`, puis VictoriaMetrics scrape ces métriques via Node Exporter.

Pour les workloads au contrat partagé, le collecteur lit uniquement les artifacts CT-locaux : résultat snapshot/prune, durée, octets traités, phase courante, diagnostic de locks et conformité/taille du cache. Il ne contacte jamais les repositories Drive pendant sa boucle de cinq minutes et n'exporte plus leur URL comme label. Les implémentations custom restent visibles via timer/service mais sont exclues des alertes d'artifacts partagés.

Le cache déclenche une investigation à partir de 1 GiB. Aucun cache n'est supprimé automatiquement : inspecter d'abord sa taille et l'identité du repository, puis appliquer explicitement la procédure Restic adaptée.

Chaque service Restic actif effectue au maximum trois retries après l'essai initial, espacés de 15 minutes. La limite systemd autorise quatre démarrages sur une fenêtre de deux heures : après quatre échecs, le service reste en échec jusqu'au prochain timer quotidien ou à une intervention explicite. Le collecteur conserve `daisy_backup_service_failed=1` pendant l'état `auto-restart`, jusqu'à la réussite d'un retry.

`Twenty` / `gardenia` est volontairement en pause : CT arrêté à la demande de l'utilisateur, `expected_state="paused"` dans le collecteur. Ne pas redémarrer CT 126 sans demande explicite.

Déployer puis vérifier le collecteur :

```bash
just daisy-backup-metrics-deploy dry-run
just daisy-backup-metrics-deploy apply daisy
ssh root@daisy 'systemctl status daisy-backup-status-metrics.timer daisy-backup-status-metrics.service --no-pager'
ssh root@daisy 'grep -E "^daisy_backup_" /var/lib/prometheus/node-exporter/daisy_backup_status.prom | head -30'
ssh myosotis 'curl -fsS -G http://127.0.0.1:8428/api/v1/query --data-urlencode "query=daisy_backup_timer_active{host=\"daisy\"}" | jq .data.result'
```

Vérifier un timer et les snapshots récents :

```bash
just daisy-app-restic-status garage lotus
just daisy-app-restic-status memos violet
just daisy-app-restic-status inspiration zinnia
just daisy-app-restic-status imagia dahlia
just daisy-app-restic-status brand peony
just daisy-app-restic-status dashboard freesia
just daisy-app-restic-status twenty gardenia
just daisy-app-restic-status oss cosmos
just daisy-app-restic-status content azalea
just daisy-app-restic-status documents lily
```

Lancer un backup manuel avec une attente bornée :

```bash
./hosts/daisy/scripts/app-restic-run.sh garage lotus 1800
./hosts/daisy/scripts/app-restic-run.sh memos violet 1800
```

Le helper déclenche le service avec `systemctl start --no-block`, ou suit le job existant si le backup est déjà actif. Il retourne `completed`, `snapshot_succeeded_prune_failed`, `failed` ou `timed_out_but_running`. Dans ce dernier cas, le backup continue dans systemd : ne pas le tuer et ne pas en démarrer un second. Suivre sa progression avec `just daisy-app-restic-status <app> <host>`.

Si le snapshot réussit mais que le prune échoue, diagnostiquer les verrous sans mutation :

```bash
just daisy-app-restic-locks garage lotus
```

Ne jamais lancer automatiquement `restic unlock`. La remédiation versionnée exige que tous les verrous soient des candidats locaux anciens, aucun processus `restic`/`rclone`, l'ensemble exact des IDs et le token de confirmation produits par le diagnostic en lecture seule. Le code de sortie service `4` empêche systemd de refaire inutilement tout le snapshot.

Si le service a épuisé ses retries, le helper réinitialise son compteur avant un nouveau démarrage. Diagnostiquer néanmoins la cause racine avant de relancer. `gardenia` / Twenty reste volontairement en pause et ne doit pas être démarré sans demande explicite.

Auditer et converger le contrat Restic partagé :

```bash
just daisy-restic-fleet-rollout plan
just daisy-restic-fleet-rollout audit
just daisy-restic-fleet-rollout apply violet memos ROLL-OUT-RESTIC-violet-memos
```

L'audit global est en lecture seule et sériel. L'apply exige une seule cible dérivée de l'inventory et refuse les jobs/processus/locks actifs. Il n'existe pas de mode `all apply`; les workloads paused/custom sont exclus. Preuves : `docs/restic/DAISY-ROLLOUT-2026-07-31.md`.

Installer ou réinstaller directement un timer depuis le repo reste possible pour un diagnostic ciblé :

```bash
just daisy-app-restic-install memos violet /opt/daisy-apps/memos/data rclone:gdrive_capsule:memos '*-*-* 02:00:00' apply
```

Les secrets restic/rclone restent dans les CTs (`/root/.config/restic/password`, `/root/.config/rclone/rclone.conf`) et ne sont pas commités. Le helper installe aussi un fichier d'exclusions pour éviter de sauvegarder les `.env` locaux.

### Client OAuth Google Drive et runtime rclone

Les backups Daisy utilisent un projet Google Cloud et un client OAuth Desktop dédiés à l'infrastructure, afin de ne pas dépendre du client public rclone, fortement partagé et moins performant. La documentation rclone recommande explicitement un client propre pour les usages réguliers. Les valeurs sensibles sont déclarées uniquement dans `hosts/daisy/secrets/daisy.yaml`, chiffré avec SOPS ; `hosts/daisy/secrets/daisy.yaml.example` documente le schéma sans secret.

Le choix retenu est un client OAuth dédié commun aux CT Daisy actifs : le quota Google observé est `defaultPerMinutePerProject`, donc multiplier les clients dans le même projet n'isolerait pas ce quota. Les fenêtres de backup sont déjà décalées et rclone est limité à un burst de 1 appel avec `pacer_min_sleep=200ms`, soit au plus 5 appels/s par processus.

Le runtime est épinglé sur l'archive officielle rclone `v1.74.4`, vérifiée par SHA-256, puis installée dans `/usr/local/bin/rclone`. Le rollout sauvegarde tout binaire préexistant à cet emplacement ; lorsqu'il n'y en avait pas, le rollback supprime la version épinglée et réactive naturellement le paquet Debian conservé dans `/usr/bin/rclone`.

Flux de rollout :

```bash
# Audit sans afficher les tokens
just daisy-restic-rclone all audit

# Plan et canary azalea/content
just daisy-restic-rclone canary dry-run
just daisy-restic-rclone canary apply

# Après validation du canary uniquement
just daisy-restic-rclone all apply

# Rollback ciblé : ancienne config + état précédent du binaire
just daisy-restic-rclone azalea rollback
```

Le script sauvegarde une seule fois la configuration historique dans `/root/.config/rclone/rclone.conf.pre-daisy-oauth`, teste la lecture et l'écriture Drive, puis vérifie `restic snapshots`. `gardenia` est absent de l'allowlist et ne peut pas être ciblé.

## Avant de migrer ou créer un service

1. Compléter l'inventaire ex-`poppy`.
2. Choisir explicitement le CT cible et ses limites.
3. Déclarer le service dans le repo.
4. Configurer les backups et le restore path.
5. Publier les services Tailscale via le golden path du repo, pas en commandes ad-hoc.

## Points connus

- `daisy` a été réinstallé en ZFS avant tout workload.
- `local-zfs` est actif et expose ~1 TB.
- `pbs-poppy` et son ancien job de backup ont été retirés ; `muscari` reste un node PVE et ne doit pas être converti en PBS sans nouvelle décision explicite.

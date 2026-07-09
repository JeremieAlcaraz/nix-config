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
- `pbs-poppy` peut rester `inactive` tant que le PBS temporaire `muscari` n'est pas configuré ;
- `prometheus-node-exporter` est `active` et écoute sur `:9100`.

## Monitoring reproductible

`daisy` doit exposer `node_exporter` pour être scrapé par `myosotis` via la liste `tailscale.monitoredHosts` de `config.nix`.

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

## Accès Proxmox

URL directe :

```text
https://host.tailnet.example:8006
```

L'UI Proxmox directe peut afficher un avertissement de certificat autosigné. Ne pas activer Tailscale Funnel pour cette UI d'administration.

## Golden path app CT

Voir `docs/daisy/app-ct-golden-path.md`.

Créer un scaffold local :

```bash
just daisy-app-new <app> <port>
```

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

| App | CTID | CT hostname | Tailscale node | Public service | Status |
| --- | ---: | --- | --- | --- | --- |
| Garage / S3 | 120 | `garage` | `garage` | `https://host.tailnet.example/` | running |
| Memos | 121 | `memos` | `memos-ct` | `https://host.tailnet.example/` | running |

`memos-ct` est volontairement distinct de `svc:memos` : le service Tailscale possède déjà le DNS public `host.tailnet.example`. Nommer le node d'implémentation `memos` créerait un conflit et un suffixe `-1`.

## Garage

Garage est le premier service restauré depuis `poppy`.

- CTID : `120`
- CT hostname : `garage`
- Runtime : Podman dans le CT
- Data : `/opt/daisy-apps/garage/data`
- Restic repo : `rclone:gdrive_capsule:garage`

Commandes :

```bash
just daisy-garage-bootstrap
just daisy-garage-render-secrets
just daisy-garage-restore        # dry-run
just daisy-garage-restore apply  # restaure/écrase les données Garage dans le CT
just daisy-garage-check
```

État validé : `garage.service` actif, bucket list OK, snapshot restic `e8af85ac` restauré.

Tailscale : `svc:s3` est basculé vers le CT `garage`; `svc:garage` est retiré car redondant.

Validation externe attendue :

```bash
curl -s -o /dev/null -w 'http=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
```

`http=403 verify=0` est OK pour une requête S3 racine non authentifiée.

## Memos

Memos est restauré depuis `poppy` dans un CT dédié.

- CTID : `121`
- CT hostname : `memos`
- Tailscale node : `memos-ct`
- Runtime : Podman dans le CT
- Data : `/opt/daisy-apps/memos/data`
- Restic repo : `rclone:gdrive_capsule:memos`
- Snapshot restauré : `e4566f3f`

Commandes de validation :

```bash
just daisy-app-check memos memos-ct
curl -s -o /dev/null -w 'http=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
```

Résultat attendu : `http=200 verify=0`.

## Avant de migrer ou créer un service

1. Compléter l'inventaire ex-`poppy`.
2. Choisir explicitement le CT cible et ses limites.
3. Déclarer le service dans le repo.
4. Configurer les backups et le restore path.
5. Publier les services Tailscale via le golden path du repo, pas en commandes ad-hoc.

## Points connus

- `daisy` a été réinstallé en ZFS avant tout workload.
- `local-zfs` est actif et expose ~1 TB.
- `pbs-poppy` est encore une référence cluster morte et sera traité dans le workstream PBS `muscari`.

# Mettre à jour Gitea sur Dandelion

> Objectif : mettre à jour Gitea de façon reproductible via le flake Nix, avec backup vérifié, snapshot de rollback et post-checks.

Contexte :

- `dandelion` = CT 134 sur `daisy` (stockage `local-zfs`), Gitea + PostgreSQL natifs NixOS.
- `services.gitea.package = giteaPkgs.gitea;` où `giteaPkgs` vient de l'input dédié **`nixpkgs-gitea`**. Bumper cet input ne met à jour que Gitea ; `nixpkgs-unstable` (Tailscale, Home Manager Darwin) reste inchangé.
- Le schéma de base est migré au premier démarrage d'une nouvelle version majeure : `nixos-rebuild --rollback` seul **ne suffit pas** à revenir en arrière.
- Règle maison : pas d'évaluation/build Nix sur `marigold` ; build sur `magnolia`, switch sur la cible depuis le cache Magnolia.

---

## En bref

1. Lire les breaking changes des releases sautées ; adapter `hosts/dandelion/configuration.nix`.
2. Backup Restic cohérent : `./hosts/dandelion/scripts/gitea-restic-run-now.sh RUN-GITEA-BACKUP-NOW`.
3. Vérifier ce backup : `gitea-restic-restore-smoke` avec `SMOKE_DATABASE` (restore complet + `pg_restore`), puis `gitea-restic-check.service`.
4. Bumper **uniquement** l'input `nixpkgs-gitea` (jamais `nixpkgs-unstable` pour ça), sur `magnolia` ; ne pas évaluer/builder sur `marigold`.
5. Build `dandelion` + `dandelion-stage` sur `magnolia`, commit + push.
6. Snapshot Proxmox du CT 134 (Gitea arrêté) : `pct snapshot 134 pre-gitea-<version>`.
7. Switch sur `dandelion` depuis le cache Magnolia : `sudo nixos-rebuild switch --flake .#dandelion` après `git reset --hard origin/main`.
8. Post-checks : `/api/v1/version`, logs `gitea`, SSH git, avertissements de config.

Rollback : la base est migrée, donc `pct rollback 134 pre-gitea-<version>` (ou restore Restic) ; `nixos-rebuild --rollback` seul ne suffit pas.

Le détail de chaque étape suit.

---

## 0) Préparation

1. Lire les breaking changes de chaque release sautée (blog Gitea) et les confronter à `hosts/dandelion/configuration.nix`.
2. Vérifier la version en prod :

```bash
curl -fsS https://host.tailnet.example/api/v1/version
```

3. Créer l'issue Gitea `[TASK] Upgrade Gitea on dandelion from X to Y`.

---

## 1) Backup complet + vérification d'intégrité (obligatoire)

Backup Restic cohérent (Gitea arrêté pendant `pg_dump` + `/var/lib/gitea`, ~3 min d'arrêt) :

```bash
./hosts/dandelion/scripts/gitea-restic-run-now.sh RUN-GITEA-BACKUP-NOW
```

Noter `snapshot_id`. Puis restore complet dans un répertoire jetable + `pg_restore` dans une base jetable (~10 min, ~18 GiB sur disque) :

```bash
ssh dandelion sudo systemd-run --unit=gitea-upgrade-restore-smoke \
  --setenv=SMOKE_DATABASE=gitea_upgrade_smoke \
  --setenv=RESTORE_ROOT=/var/tmp/gitea-upgrade-smoke \
  -p TimeoutStartSec=10800 --service-type=oneshot --no-block \
  /run/current-system/sw/bin/gitea-restic-restore-smoke
ssh dandelion sudo journalctl -u gitea-upgrade-restore-smoke -o cat -n 40 --no-pager
```

Attendu : `restoring snapshot <snapshot_id>`, `database_restore_tables>0`, `restore_repository_count>0`, `pg_restore_list=ok`.

Contrôle structurel du dépôt Restic (lecture d'un échantillon de 5 %) :

```bash
ssh dandelion sudo systemctl start gitea-restic-check.service
ssh dandelion systemctl show gitea-restic-check -p Result
```

---

## 2) Bump de la version (sur magnolia)

Modifier si besoin la config (breaking changes), puis mettre à jour l'input dédié depuis un clone temporaire sur `magnolia` :

```bash
ssh magnolia git clone -q --depth 1 ssh://gitea@dandelion:2222/jeremiealcaraz/infra.git /tmp/infra-gitea-upgrade
# copier les fichiers modifiés localement vers /tmp/infra-gitea-upgrade si nécessaire
ssh magnolia nix flake update nixpkgs-gitea --flake /tmp/infra-gitea-upgrade
ssh magnolia nix eval --raw /tmp/infra-gitea-upgrade#nixosConfigurations.dandelion.config.services.gitea.package.version
scp magnolia:/tmp/infra-gitea-upgrade/flake.lock flake.lock
```

Vérifier que `git diff flake.lock` ne touche que `nixpkgs-gitea`.

---

## 3) Build de validation (sur magnolia, remplit le cache)

```bash
ssh magnolia nix build --no-link --print-out-paths \
  /tmp/infra-gitea-upgrade#nixosConfigurations.dandelion.config.system.build.toplevel \
  /tmp/infra-gitea-upgrade#nixosConfigurations.dandelion-stage.config.system.build.toplevel
```

Si ça casse ici, **on n'applique pas** en prod. Puis commit + push (référencer l'issue).

---

## 4) Snapshot Proxmox de rollback

Juste avant le switch, Gitea arrêté pour un état disque propre :

```bash
ssh dandelion sudo systemctl stop gitea
# sur daisy (ou via l'API Proxmox) :
pct snapshot 134 pre-gitea-<version>
```

Le switch redémarre Gitea.

---

## 5) Déploiement (cache Magnolia)

```bash
ssh magnolia 'cd /etc/nixos && sudo git fetch origin && sudo git reset --hard origin/main && nix build .#nixosConfigurations.dandelion.config.system.build.toplevel'
ssh dandelion 'cd /etc/nixos && sudo git fetch origin && sudo git reset --hard origin/main && sudo nixos-rebuild switch --flake .#dandelion'
```

---

## 6) Post-checks

```bash
curl -fsS https://host.tailnet.example/api/v1/version
ssh dandelion systemctl is-active gitea postgresql
ssh dandelion sudo journalctl -u gitea -b -n 120 --no-pager   # migrations, WARN/ERROR de config
git ls-remote gitea@host.tailnet.example:jeremiealcaraz/infra.git HEAD   # SSH git
```

Vérifier aussi : bandeau d'avertissements de configuration dans *Administration du site*, login UI, un push, un workflow Actions sur Tulip.

---

## 7) Rollback (si incident)

1. Rollback complet (binaire **et** base) : `pct rollback 134 pre-gitea-<version>` sur daisy, puis `pct start 134`.
2. À défaut : `nixos-rebuild switch --rollback` puis restore Restic du snapshot de l'étape 1 (`docs/guides/gitea-backup-restore.md`).

Supprimer le snapshot Proxmox une fois l'upgrade validé quelques jours (il retient de l'espace ZFS).

---

## Checklist

- [ ] Breaking changes relus et traités
- [ ] Backup Restic manuel OK + restore smoke OK + `restic check` OK
- [ ] Build `dandelion` et `dandelion-stage` OK sur magnolia
- [ ] Commit/push référencant l'issue
- [ ] Snapshot Proxmox pris
- [ ] Switch OK, version attendue, logs propres
- [ ] SSH/HTTPS/UI/Actions OK

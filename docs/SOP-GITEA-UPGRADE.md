# SOP — Mise à jour de Gitea sur dandelion

> Objectif : mettre à jour Gitea de façon reproductible via le flake Nix, avec backup, validation et rollback.

---

## 0) Pré-requis

- Repo à jour sur la machine d’admin (ex: `marigold`) :
  - `cd ~/code/nix-config`
  - `git pull --ff-only`
- Accès SSH à `dandelion`
- Services backup Gitea opérationnels (`gitea-backup.service`)

---

## 1) Vérifier la version actuelle

Depuis le repo `nix-config` :

```bash
nix eval --raw .#nixosConfigurations.dandelion.config.services.gitea.package.version
```

Sur `dandelion` (version réellement en prod) :

```bash
ssh jeremie@dandelion 'gitea --version'
```

---

## 2) Prendre un backup juste avant upgrade (obligatoire)

```bash
ssh jeremie@dandelion 'sudo systemctl start gitea-backup.service'
ssh jeremie@dandelion 'sudo systemctl status gitea-backup.service --no-pager'
ssh jeremie@dandelion 'ls -lt /var/backups/gitea | head -5'
```

Option suivi live :

```bash
ssh jeremie@dandelion 'sudo journalctl -u gitea-backup -f'
```

---

## 3) Mettre à jour l’input qui fournit Gitea

`dandelion` utilise `services.gitea.package = unstablePkgs.gitea;`, donc il faut mettre à jour `nixpkgs-unstable` :

```bash
cd ~/code/nix-config
nix flake lock --update-input nixpkgs-unstable
```

Vérifier ce qui a changé :

```bash
git diff -- flake.lock
```

Vérifier la nouvelle version Gitea ciblée :

```bash
nix eval --raw .#nixosConfigurations.dandelion.config.services.gitea.package.version
```

---

## 4) Build de validation avant déploiement

```bash
nix build .#nixosConfigurations.dandelion.config.system.build.toplevel
```

Si ça casse ici, **on n’applique pas** en prod.

---

## 5) Déployer sur dandelion

### Option A — depuis dandelion

```bash
ssh jeremie@dandelion
cd /etc/nixos
git pull --ff-only
sudo nixos-rebuild switch --flake .#dandelion
```

### Option B — depuis la machine d’admin (si ton setup le permet)

```bash
cd ~/code/nix-config
sudo nixos-rebuild switch --flake .#dandelion --target-host jeremie@dandelion --use-remote-sudo
```

---

## 6) Post-checks (smoke tests)

```bash
# Service up
ssh jeremie@dandelion 'systemctl is-active gitea && systemctl is-active postgresql'

# Version API
curl -fsS http://dandelion:3000/api/v1/version

# Logs récents
ssh jeremie@dandelion 'sudo journalctl -u gitea -n 80 --no-pager'

# Runner (si utilisé)
ssh jeremie@dandelion 'systemctl status podman-gitea-runner --no-pager'
```

Vérifs fonctionnelles recommandées :
- login UI
- clone/push sur un repo de test
- exécution d’un workflow Actions simple

---

## 7) Commit de traçabilité

```bash
cd ~/code/nix-config
git add flake.lock
git commit -m "chore(dandelion): bump nixpkgs-unstable (gitea update)"
git push
```

---

## 8) Rollback (si incident)

Rollback immédiat :

```bash
ssh jeremie@dandelion 'sudo nixos-rebuild switch --rollback'
```

Puis re-check :

```bash
ssh jeremie@dandelion 'systemctl status gitea --no-pager'
```

Si besoin de restauration de données (cas grave), utiliser :
- `docs/GITEA-BACKUP-RESTORE.md`

---

## Checklist rapide (copier/coller PR)

- [ ] Version actuelle notée
- [ ] Backup manuel exécuté et vérifié
- [ ] `nixpkgs-unstable` mis à jour
- [ ] Build `dandelion` OK
- [ ] `nixos-rebuild switch` OK
- [ ] API/version + login + push test OK
- [ ] Runner OK (si utilisé)
- [ ] `flake.lock` commit/push
- [ ] Plan rollback prêt

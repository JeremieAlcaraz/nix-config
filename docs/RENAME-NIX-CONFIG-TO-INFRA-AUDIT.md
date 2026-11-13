# Audit de renommage `nix-config` → `infra`

Date: 2026-05-08

## Objectif

Évaluer l'impact d'un renommage du dépôt historique `nix-config` vers `infra`, en tenant compte des références locales sous `~/c`, des remotes Git, des workflows Gitea/GitHub, des scripts d'installation et des chemins codés en dur.

Recommandation nominale: renommer le dépôt en **`infra`**.

## Méthode de scan

Scan global depuis `~/c`, en incluant fichiers cachés et fichiers ignorés par Git, avec exclusions seulement pour les gros artefacts techniques:

```bash
cd ~/c
rg --hidden --no-ignore -i 'nix-config' . \
  --glob '!**/.git/objects/**' \
  --glob '!**/.git/pack/**' \
  --glob '!**/node_modules/**' \
  --glob '!**/target/**' \
  --glob '!**/.direnv/**' \
  --glob '!**/.venv/**' \
  --glob '!**/result/**' \
  --glob '!**/result-*' \
  --glob '!**/.next/**' \
  --glob '!**/dist/**' \
  --glob '!**/build/**'
```

Scan complémentaire des noms de fichiers/dossiers avec `fd`:

```bash
fd --hidden --no-ignore 'nix-config' . \
  --exclude .git \
  --exclude node_modules \
  --exclude target \
  --exclude .direnv \
  --exclude .venv \
  --exclude dist \
  --exclude build \
  --exclude .next
```

## Résultat global du second scan

Occurrences de contenu trouvées: **4445**.

Répartition par dossier top-level sous `~/c`:

```text
agents               3328
pkm                   629
nix-config            318
j12zdotcom            119
dotfiles               26
inspiration              17
backup-code-project     4
prompt-lib-img          4
```

Différence avec le premier scan: le worktree `nix-config-poppy-mvp` a été supprimé après sauvegarde de sa branche, donc ses occurrences ne sont plus présentes.

## Noms de fichiers/dossiers contenant `nix-config`

```text
./agents/harness/pi/sessions/--Users-jeremiealcaraz-c-nix-config--/
./agents/harness/pi/sessions/--Users-jeremiealcaraz-c-nix-config-hosts-poppy--/
./agents/harness/omp/sessions/-c-nix-config/
./agents/harness/pi/sessions/-c-nix-config-hosts-poppy/
./agents/harness/pi/sessions/-c-nix-config/
./nix-config/
./pkm/_archive/content-out/tasks-2026-05-05/check-nix-config-il-me-parle-tellement-gi.md
./pkm/content/refactor-nix-config.md
./pkm/content/1-thread-chatgpt-improve-nix-config-with-need-fo.md
./pkm/content/nix-config.md
./pkm/content/seed-nix-config.md
```

À traiter impérativement: `./nix-config/`.

À ignorer ou traiter plus tard: sessions agents et notes PKM historiques.

## État du dépôt courant

Références dans le repo courant, hors `.git`: **302**.

Zones principales:

```text
nix-config/docs        118
nix-config/_factory    131
nix-config/iso           9
nix-config/scripts      11
nix-config/modules       7
nix-config/hosts         4
nix-config/.gitea        2
nix-config/.github       1
```

Fichiers du repo courant les plus touchés lors de l’audit (relevé historique : certains chemins ont depuis été retirés) :

```text
22 docs/DEPLOYMENT_WORKFLOWS.md
19 _factory/epic-poppy-gitea-registry-pinned-images/lot-issues.md
17 docs/poppy/golden-recipe-gitea-registry-app.md
15 _factory/epic-poppy-twenty-deploy/lot-issues.md
15 _factory/epic-poppy-twenty-deploy/lot-issues.md.bak
14 _factory/epic-poppy-restic-single-mode-stabilization/lot-issues.md
11 docs/golden-path-home-manager.md
9  _factory/epic-poppy-backup-restic/lot-issues.md
9  _factory/epic-poppy-declarative-monitoring-and-rebuild/lot-issues.md
8  justfile
8  docs/DEPLOYMENT-ARCHITECTURE.md
8  _factory/epic-home-manager-soc-after-dotfiles-extraction/lot-issues.md
7  _factory/epic-poppy-lightweight-gitops-runtime/spec.md
7  _factory/epic-poppy-lightweight-gitops-runtime/tasks-plan.md
6  iso/flake.nix
6  docs/DEPLOYMENT.md
5  docs/MIMOSA_WEBSERVER_SETUP.md
5  docs/SOP-GITEA-UPGRADE.md
5  docs/CONFIGURATION.md
4  scripts/test-n8n-update.sh
3  modules/home-manager/git.nix
3  shell.nix
3  modules/home-manager/dev-mode.nix
3  scripts/install-nixos.sh
```

## Classification opérationnelle

Cette section fige le tri utilisé pour la migration. Elle évite de traiter toutes les occurrences `nix-config` de la même manière.

| Classe | Action | Exemples | Issue |
| --- | --- | --- | --- |
| Critique forge | Remplacer pendant la bascule Gitea/GitHub | `jeremiealcaraz/nix-config`, `nix-config.git`, remotes Git | #165, #168 |
| Critique automation | Remplacer avant de relancer les workflows | `.gitea/workflows/*`, `.github/workflows/*`, `prompt-lib-img/.gitea/workflows/release-image.yml` | #168, #172 |
| Critique bootstrap | Remplacer avant de dépendre d'un install/recovery | `scripts/install-nixos.sh`, `iso/flake.nix`, `iso/custom-installer.nix` | #169 |
| Critique local/HM | Remplacer, mais protégé par symlink temporaire | `justfile`, `modules/home-manager/*`, `hosts/poppy/inventory.yaml` | #166, #170 |
| Documentation courante | Nettoyer après validation fonctionnelle | `README.md`, `AGENTS.md`, docs runbook encore utilisées | #177 |
| Historique/archives | Ne pas modifier dans la phase opérationnelle | `agents/harness/*/sessions`, `pkm`, anciens `_factory/lot-issues.md` | hors scope immédiat |

Règle de décision: une référence est **critique** si elle peut être exécutée par un humain, un workflow, un script de bootstrap, Home Manager ou un service automatisé. Une référence est **historique** si elle ne sert qu'à relire une décision passée, une ancienne issue, un log ou une archive.

## Exceptions assumées temporairement

Pendant la migration, certaines références à `nix-config` peuvent rester volontairement présentes:

- URLs d'issues Gitea historiques dans `_factory/*/lot-issues.md` tant que le repo Gitea n'est pas renommé.
- Mention historique du type “ce dépôt s'appelait auparavant `nix-config`”.
- Symlink local temporaire `~/code/nix-config -> ~/infra`.
- Chemins temporaires internes à un script uniquement si le remote cloné cible déjà `infra` et que le nom local ne fuit pas dans la configuration durable.

Ces exceptions doivent être revues à l'étape #175 puis nettoyées si elles ne sont plus nécessaires.

## Impacts critiques

### 1. Renommer le dépôt Gitea

Actuel:

```text
jeremiealcaraz/nix-config
```

Cible:

```text
jeremiealcaraz/infra
```

Impact: toutes les URLs `http(s)://.../jeremiealcaraz/nix-config` et SSH `gitea@...:jeremiealcaraz/nix-config.git` devront être mises à jour pour les flux actifs.

### 2. Mettre à jour les remotes Git locaux

Remotes actuels observés:

```text
origin  gitea@host.tailnet.example:jeremiealcaraz/nix-config.git
github  https://github.com/JeremieAlcaraz/nix-config.git
```

Remotes cibles:

```text
origin  gitea@host.tailnet.example:jeremiealcaraz/infra.git
github  https://github.com/JeremieAlcaraz/infra.git
```

### 3. Workflow externe `prompt-lib-img`

Fichier:

```text
~/code/prompt-lib-img/.gitea/workflows/release-image.yml
```

Références critiques:

```bash
NIX_CONFIG_REPO="jeremiealcaraz/nix-config"
git clone ... nix-config
cd nix-config
```

Impact: ce workflow ouvre des PR automatiques vers le repo infra. Il doit cibler `jeremiealcaraz/infra`. Le dossier de clone local peut rester `nix-config` pour compat technique, mais il serait plus cohérent de le renommer en `infra`.

### 4. Workflows dans le repo courant

Fichiers:

```text
.gitea/workflows/update-n8n.yaml
.gitea/workflows/poppy-auto-deploy-release.yml
.github/workflows/update-n8n-next.yml
```

Références actives:

```yaml
GITEA_REPOSITORY: jeremiealcaraz/nix-config
```

et fallback:

```bash
jeremiealcaraz/nix-config
```

À remplacer par `jeremiealcaraz/infra`.

### 5. Scripts d'installation / ISO

Fichiers:

```text
iso/flake.nix
scripts/install-nixos.sh
iso/custom-installer.nix
```

Références critiques:

```bash
git clone http://dandelion:3000/jeremiealcaraz/nix-config /tmp/nix-config
cd /tmp/nix-config/scripts
```

```bash
NIX_CONFIG_REPO_URL:-http://${GITEA_HOST}:3000/jeremiealcaraz/nix-config.git
```

À migrer vers `infra`. Pour limiter le risque, garder temporairement `/tmp/nix-config` est possible, mais `/tmp/infra` sera plus clair après migration.

### 6. Config centrale

Fichier:

```text
config.nix
```

Référence:

```nix
sshUrl = "gitea@dandelion:jeremiealcaraz/nix-config.git";
```

À remplacer par:

```nix
sshUrl = "gitea@dandelion:jeremiealcaraz/infra.git";
```

### 7. Chemins locaux codés en dur

Exemples trouvés:

```text
~/code/nix-config
~/code/nix-config
/root/c/nix-config
/home/jeremie/nix-config
/root/nix-config
```

Fichiers notables:

```text
justfile
modules/home-manager/dev-mode.nix
modules/home-manager/git.nix
hosts/poppy/inventory.yaml
hosts/poppy/AGENTS.md
docs/TAILSCALE-SERVICES.md
docs/SOP-GITEA-UPGRADE.md
_docs/how-to-update-gitea-on-dandelion.md
scripts/test-whitelily-secrets.sh
```

Recommandation: remplacer les chemins actifs par `infra`, mais créer un symlink temporaire local pour amortir les scripts oubliés:

```bash
ln -s ~/infra ~/code/nix-config
```

### 8. Home Manager / dotfiles

Fichiers:

```text
modules/home-manager/dev-mode.nix
modules/home-manager/git.nix
```

Exemples:

```nix
repoRootDefault = "${config.home.homeDirectory}/c/nix-config";
description = "Chemin absolu vers le repo nix-config.";
```

À renommer vers `infra` pour éviter que HM réinstalle ou référence l'ancien chemin.

### 9. Justfile / opérations Proxmox

Fichier:

```text
justfile
```

Références critiques:

```bash
git -C ~/code/nix-config/main ...
rsync ... crocus:/root/c/nix-config/
cd /root/c/nix-config/hosts/acacia/packer
```

À revoir attentivement. Certaines commandes semblent liées à une ancienne convention `~/code/nix-config/main` et méritent peut-être d'être supprimées ou modernisées plutôt que renommées mécaniquement.

## Impact résolu: ancien worktree MVP

Ancien worktree:

```text
~/code/nix-config-poppy-mvp
```

État: supprimé.

Les changements utiles ont été commités et poussés sur:

```text
origin/feat/poppy-runtime-mvp
```

Commits conservés:

```text
52eb30c5 feat(poppy): preserve runtime MVP preflight work
afc529c3 feat(poppy): add service contract schema + scaffold groundwork
```

Donc il n'y a plus de deuxième dossier local à gérer pendant le renommage.

## Bruit / non prioritaire

À ne pas traiter dans la phase opérationnelle:

```text
agents/harness/*/sessions/*
pkm/content/*
pkm/_archive/*
_factory/*/lot-issues.md historiques
docs anciennes purement historiques
```

Justification: ce sont des traces, archives, notes personnelles ou URLs d'issues historiques. Les modifier massivement ajouterait du bruit sans améliorer le fonctionnement.

## Plan de rollback et fenêtre de migration

### Principe

Le rename doit rester réversible jusqu'à validation complète. Le filet de sécurité principal est double:

1. ne supprimer aucune donnée Git;
2. garder temporairement un symlink local `~/code/nix-config -> ~/code/infra`.

Chaque étape de migration doit avoir un point de contrôle avant de passer à la suivante.

### Pré-checks obligatoires

Avant toute opération de rename:

```bash
cd ~/code/nix-config
git status --short
git log --oneline --decorate -3
git remote -v
git fetch origin
git branch -vv | sed -n '1,20p'
```

Conditions attendues:

- `main` propre;
- `main` poussé sur `origin/main`;
- branche `feat/poppy-runtime-mvp` déjà poussée;
- aucune opération de déploiement critique en cours;
- accès Gitea fonctionnel;
- token Gitea disponible dans `~/.config/tea/config.yml`.

### Fenêtre de migration recommandée

Durée estimée: 30 à 60 minutes.

Pendant cette fenêtre:

- éviter de lancer des workflows release d'apps qui ouvrent des PR infra;
- éviter les déploiements NixOS/Poppy non urgents;
- ne pas lancer les scripts d'installation ISO/bootstrap;
- garder un terminal ouvert dans le repo avant rename et un terminal de secours dans `~/c`.

### Points stop/go

| Étape | Go si... | Stop si... |
| --- | --- | --- |
| Avant rename forge | `git status` propre et `origin/main` à jour | changements locaux non commités ou Gitea inaccessible |
| Après rename forge | `git fetch` fonctionne avec le nouveau remote | nouveau slug inaccessible ou permissions cassées |
| Après rename local | `git -C ~/code/infra status` fonctionne et symlink OK | dossier absent, symlink cassé, remote non fonctionnel |
| Après corrections critiques | scans critiques ne montrent plus de références actives | workflows/scripts pointent encore vers l'ancien slug |
| Avant suppression symlink | plusieurs jours sans incident | une commande active utilise encore `~/code/nix-config` |

### Rollback par étape

#### Rollback forge

Si le rename Gitea `nix-config -> infra` casse les accès:

1. Renommer le repo Gitea de `infra` vers `nix-config`.
2. Restaurer les remotes locaux:

```bash
cd ~/infra  # ou ~/code/nix-config selon étape atteinte
git remote set-url origin gitea@host.tailnet.example:jeremiealcaraz/nix-config.git
git remote set-url github https://github.com/JeremieAlcaraz/nix-config.git
```

3. Vérifier:

```bash
git fetch origin
git remote -v
```

#### Rollback dossier local

Si le rename local casse l'environnement:

```bash
cd ~/c
rm -f nix-config
mv infra nix-config
```

Puis vérifier:

```bash
git -C ~/code/nix-config status
```

Si un symlink avait été créé mais que le dossier `infra` est correct, ne pas rollback immédiatement: corriger plutôt le script fautif ou garder le symlink jusqu'à la fin de la période de transition.

#### Rollback remotes seulement

Si seul le remote est faux:

```bash
cd ~/infra
git remote set-url origin gitea@host.tailnet.example:jeremiealcaraz/nix-config.git
git remote set-url github https://github.com/JeremieAlcaraz/nix-config.git
git fetch origin
```

#### Rollback des commits de correction

Les corrections de références doivent être en commits isolés. En cas de casse applicative:

```bash
git log --oneline --decorate -5
git revert <commit>
git push origin main
```

Ne pas faire de reset destructif sur `main` une fois poussé.

#### Rollback workflows externes

Pour `prompt-lib-img`, si les PR release ne s'ouvrent plus:

1. Revenir temporairement au slug précédent dans `.gitea/workflows/release-image.yml` si le repo a été restauré côté Gitea.
2. Sinon, corriger `NIX_CONFIG_REPO` vers le slug réellement disponible.
3. Relancer un dry-run ou une release test non destructive si possible.

#### Rollback bootstrap/install

Si un script d'installation casse:

- vérifier d'abord si l'ancien slug redirige vers le nouveau;
- sinon restaurer temporairement la variable d'environnement documentée, par exemple `NIX_CONFIG_REPO_URL`, vers le repo accessible;
- ne pas reconstruire une ISO avant d'avoir validé le clone Git manuellement.

### Validation post-rollback

Après tout rollback:

```bash
git remote -v
git fetch origin
git status --short
rg --hidden --no-ignore -n 'jeremiealcaraz/infra|jeremiealcaraz/nix-config|nix-config.git|infra.git' . --glob '!**/.git/**'
```

Le but n'est pas d'avoir zéro occurrence, mais de vérifier que les références opérationnelles correspondent au nom réellement actif côté forge.

### Sortie de fenêtre

La fenêtre de migration peut être considérée terminée quand:

- `git fetch origin` fonctionne;
- `git push --dry-run origin main` fonctionne;
- les workflows critiques ciblent le bon slug;
- les scripts bootstrap cloneraient le bon repo;
- le symlink de compatibilité existe;
- les issues de migration réalisées sont mises à jour.

## Plan recommandé de migration

### Phase 0 — Préparation

- Vérifier que `main` est propre et poussé.
- Vérifier que `feat/poppy-runtime-mvp` est poussé.
- Prévenir qu'un rename repo Gitea/GitHub va casser les clones le temps de mettre à jour les remotes.

### Phase 1 — Renommage forge

1. Renommer le repo Gitea `nix-config` → `infra`.
2. Renommer le mirror GitHub si encore utilisé.
3. Vérifier si Gitea/GitHub fournissent une redirection automatique depuis l'ancien slug.

### Phase 2 — Renommage local

```bash
cd ~/c
mv nix-config infra
ln -s ~/infra ~/code/nix-config
```

Le symlink est temporaire et sert de filet de sécurité.

### Phase 3 — Remotes

Dans `~/infra`:

```bash
git remote set-url origin gitea@host.tailnet.example:jeremiealcaraz/infra.git
git remote set-url github https://github.com/JeremieAlcaraz/infra.git
```

### Phase 4 — Corrections critiques dans `infra`

À traiter en priorité:

```text
config.nix
.gitea/workflows/update-n8n.yaml
.gitea/workflows/poppy-auto-deploy-release.yml
.github/workflows/update-n8n-next.yml
scripts/install-nixos.sh
iso/flake.nix
iso/custom-installer.nix
justfile
modules/home-manager/dev-mode.nix
modules/home-manager/git.nix
hosts/poppy/inventory.yaml
hosts/poppy/AGENTS.md
```

### Phase 5 — Repos externes actifs

À traiter ensuite:

```text
~/code/prompt-lib-img/.gitea/workflows/release-image.yml
```

Puis vérifier `j12zdotcom`, `inspiration`, `dotfiles` pour les références réellement actives.

### Phase 6 — Validation

Commandes de validation proposées:

```bash
rg --hidden --no-ignore -n 'jeremiealcaraz/nix-config|/c/nix-config|~/code/nix-config|nix-config.git' ~/infra \
  --glob '!**/.git/**'

git remote -v
nix flake metadata
```

Optionnel selon temps:

```bash
nix flake check
```

### Phase 7 — Nettoyage progressif

- Mettre à jour les docs courantes.
- Laisser les archives historiques si elles sont clairement anciennes.
- Supprimer le symlink `~/code/nix-config` après quelques jours/semaines sans incident.

## Commandes de re-scan à utiliser pendant les tâches

Scan large sous `~/c`:

```bash
cd ~/c
rg --hidden --no-ignore --line-number --column -i 'nix-config' . \
  --glob '!**/.git/objects/**' \
  --glob '!**/.git/pack/**' \
  --glob '!**/node_modules/**' \
  --glob '!**/target/**' \
  --glob '!**/.direnv/**' \
  --glob '!**/.venv/**' \
  --glob '!**/result/**' \
  --glob '!**/result-*' \
  --glob '!**/.next/**' \
  --glob '!**/dist/**' \
  --glob '!**/build/**'
```

Scan critique dans le repo après migration:

```bash
cd ~/infra
rg --hidden --no-ignore --line-number \
  'jeremiealcaraz/nix-config|nix-config\.git|/c/nix-config|~/code/nix-config|~/code/nix-config' \
  . --glob '!**/.git/**'
```

Scan des noms de fichiers/dossiers:

```bash
cd ~/c
fd --hidden --no-ignore 'nix-config' . \
  --exclude .git \
  --exclude node_modules \
  --exclude target \
  --exclude .direnv \
  --exclude .venv \
  --exclude dist \
  --exclude build \
  --exclude .next
```

## Statut de l'audit verrouillé

Statut: **prêt pour exécution**.

L'audit couvre désormais:

- les références de contenu sous `~/c`;
- les noms de fichiers/dossiers;
- les références internes au repo hors `.git`;
- les remotes Git;
- le worktree MVP supprimé et sauvegardé sur branche;
- les workflows internes et externes connus;
- la classification critique vs historique;
- les commandes de re-scan à utiliser pendant la migration.

La tâche suivante doit donc porter sur le rollback et la fenêtre de migration (#163), pas sur un nouveau scan général sauf si un nouveau repo ou workflow actif est découvert.

## Audit autres repos actifs sous `~/c` — 2026-05-09

Repos scannés: 24 repos Git sous `~/c`.

| Repo | Résultat | Action |
|---|---:|---|
| `agents` | 2 refs actives | corrigé dans skill Tailscale |
| `backup-code-project` | 4 refs actives/docs | corrigé exemples restore/README |
| `dotfiles` | 19 refs dont scripts actifs | corrigé `sesh`, `hm-switch`, `show-link-hm`, `starship`, README |
| `j12zdotcom/main` | refs workflow/docs | corrigé libellés action deploy + README action |
| `j12zdotcom/dev` | 2 refs docs | corrigé README actif |
| `inspiration` | 5 refs `_factory` | laissé historique |
| `pkm` | nombreuses refs contenu/archives | laissé contenu historique/knowledge base |

Refs restantes connues: documentation/archives uniquement (`pkm`, `_factory`, docs historiques j12z/dotfiles). Aucune référence active bloquante identifiée après correction.

## Conclusion

Le renommage vers `infra` est faisable. Les risques principaux sont opérationnels, pas conceptuels: workflows CI, scripts d'installation, remotes Git et chemins locaux codés en dur.

Le coût est maîtrisable si le rename est fait en deux temps:

1. rename forge + chemins critiques + symlink de compat;
2. nettoyage documentaire progressif.

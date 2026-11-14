# Séparation des rôles entre `infra` et `dotfiles`

## Décision

Décision détaillée: [ADR — Scope Home Manager après extraction des dotfiles vers Dotbot](../decisions/2026-06-02-home-manager-scope-after-dotbot.md).

Inventaire courant: [Inventaire du scope Home Manager après extraction Dotbot](../reference/home-manager-scope.md).

La machine utilise maintenant une séparation simple:

- `dotfiles` = contenu utilisateur + packages Homebrew
- `infra` = orchestration Nix/Home Manager/nix-darwin

## `dotfiles`

Source de vérité pour:

- les fichiers de config applicatifs
- le [Brewfile](~/code/dotfiles/Brewfile)
- les commandes `just` liées à Brew
- le bootstrap Brew d'une machine neuve

Exemples:

- `nvim/`
- `wezterm/`
- `zsh/`
- `Brewfile`
- `scripts/bootstrap-brew.sh`

## `infra`

Source de vérité pour:

- les déclarations Home Manager
- les déclarations nix-darwin
- les symlinks vers `dotfiles`
- les wrappers, variables d'environnement et services
- les secrets et modules Nix

Exemples:

- `nix/home/marigold.nix`
- `hosts/marigold/configuration.nix`
- `nix/modules/home-manager/*`
- `flake.nix`

## Règles pratiques

### Ajouter un package Brew

Éditer:

- [Brewfile](~/code/dotfiles/Brewfile)

Puis appliquer:

```bash
cd ~/code/dotfiles
just brew-install-packages
```

Les applications macOS se déclarent aussi dans le Brewfile, avec `cask "<app>"`.

### Ajouter un package Nix

Utiliser cette voie seulement pour un package voulu déclaratif côté Nix : l’ajouter à `home.packages` dans `nix/home/marigold.nix` (`unstable.<pkg>` si une version récente est nécessaire). Une dépendance requise uniquement par un outil se déclare près de son module, par exemple `programs.yazi.yaziPlugins.runtimeDeps`.

Chercher le nom sur <https://search.nixos.org/packages> ou depuis Magnolia ; ne pas lancer d’évaluation Nix sur Marigold sans approbation explicite. Appliquer ensuite avec `darwin-rebuild switch --flake .#marigold`, puis vérifier `command -v <binaire>`.

### Modifier une config applicative

Éditer le fichier dans `dotfiles`.

Lancer `home-manager switch` seulement si tu changes la déclaration du lien, pas pour une simple édition de contenu.

### Modifier le système ou les liens

Éditer dans `infra` si tu touches:

- un `xdg.configFile`
- un `home.file`
- une variable d'environnement
- un wrapper
- un service `launchd`
- un réglage macOS

Avant de réintroduire un lien Home Manager vers un dotfile utilisateur, vérifier que ce chemin n'est pas déjà possédé par Dotbot. Le garde-fou statique doit rester vert:

```bash
just check-hm-scope
```

Si le check échoue, garder le fichier côté Dotbot sauf justification explicite et mise à jour de l'allowlist dans `scripts/check-hm-scope.sh`.

## Ce qu'on évite

On évite désormais de piloter Homebrew depuis `nix-darwin`.

Pourquoi:

- moins de noeuds mentaux
- une seule commande claire pour les packages Brew
- pas besoin de rebuild Nix pour ajouter un package Brew
- moins de confusion entre packages Nix et packages Brew

## Règle de décision

La règle reste simple:

- package Brew voulu mutable et facilement upgradable: `dotfiles/Brewfile`
- package voulu déclaratif côté Nix: `home.packages` ou module dédié

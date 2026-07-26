# Inventaire du scope Home Manager après extraction Dotbot

Date: 2026-06-02

## Objectif

Cet inventaire fige l'état courant de la séparation entre `infra` et `dotfiles` pour Marigold.

- `infra` / Home Manager garde l'orchestration déclarative: paquets, services, wrappers, secrets, activation et quelques liens non éditables.
- `dotfiles` / Dotbot possède les dotfiles applicatifs éditables et les liens directs vers `~/.config` ou la racine `$HOME`.

Le garde-fou associé est:

```bash
just check-hm-scope
```

## Home Manager conserve

Dans `nix/home/marigold.nix`, `xdg.configFile` reste limité à l'allowlist contrôlée par `scripts/check-hm-scope.sh`:

- `nix-test.txt`
- `raycast/scripts`
- `git/ignore`
- `glow/glow.yml`
- `keyboardcowboy`
- `nushell/env.nu`
- `nushell/config.nu`
- `nushell/broot.nu`
- `fish/conf.d/broot.fish`
- `navi/config.yaml`
- `navi/config.toml`
- `navi/cheats`
- `broot/conf.hjson`
- `broot/verbs.hjson`
- `git/templates/hooks/pre-commit`
- `git/templates/hooks/commit-msg`
- `git/templates/hooks/prepare-commit-msg`

Home Manager conserve aussi les responsabilités non-dotfiles:

- `home.packages` et programmes Home Manager;
- secrets SOPS et chemins sensibles déclaratifs;
- wrappers utilisateur sous `~/.local/bin`;
- services/LaunchAgents et activation hooks;
- safety nets de migration, notamment les preflights contre liens cassés ou conflits Dotbot.

## Dotbot possède les dotfiles éditables

Dotbot est la source de vérité pour les fichiers applicatifs éditables, notamment:

- `gh`
- `ripgrep`
- `starship.toml`
- `bat/themes`
- `fd/ignore`
- `nvim`
- `wezterm`
- `tmux`
- `yazi`
- `sesh`
- `television`
- `zsh`
- `hammerspoon`
- `doom`
- `emacs`

Les fichiers zsh racine sont également possédés par Dotbot et pointent vers `~/code/dotfiles/zsh`:

- `~/.zshenv`
- `~/.zprofile`
- `~/.zshrc`

Home Manager ne doit pas les réintroduire via `home.file`.

## État runtime vérifié

Sur Marigold:

```text
~/.zshenv  -> ~/code/dotfiles/zsh/.zshenv
~/.zprofile -> ~/code/dotfiles/zsh/.zprofile.marigold
~/.zshrc -> ~/code/dotfiles/zsh/.zshrc
~/.config/bat/themes -> ~/code/dotfiles/bat/themes
~/.config/fd/ignore -> ~/code/dotfiles/fd/ignore
```

## Règle de maintenance

Pour ajouter un nouveau lien HM vers `~/.config` ou `$HOME`:

1. vérifier si le fichier est un dotfile éditable;
2. si oui, le déclarer côté Dotbot;
3. si non, ajouter explicitement le chemin à l'allowlist de `scripts/check-hm-scope.sh` avec une justification claire;
4. lancer `just check-hm-scope` avant commit.

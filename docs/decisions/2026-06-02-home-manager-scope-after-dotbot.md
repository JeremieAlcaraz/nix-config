# Décision — périmètre de Home Manager après l’extraction des dotfiles vers Dotbot

Date: 2026-06-02
Statut: accepté

## Contexte

Historiquement, Home Manager gérait à la fois:

- des paquets et programmes utilisateur;
- des services et wrappers;
- des secrets;
- de nombreux liens de dotfiles vers `~/.config` et `$HOME`.

Cette approche rendait les dotfiles moins éditables et créait de la friction avec les outils qui attendent des chemins directs vers le repo `dotfiles`.

La migration progressive a déplacé les dotfiles applicatifs éditables vers Dotbot.

## Décision

Home Manager reste la couche d'orchestration déclarative.

Il peut gérer:

- paquets Nix et programmes Home Manager;
- secrets SOPS;
- wrappers et scripts générés;
- services utilisateur et LaunchAgents;
- activation hooks et safety nets;
- quelques liens non éditables explicitement autorisés.

Dotbot devient la source de vérité pour les dotfiles applicatifs éditables, notamment les configurations sous `~/.config` et les fichiers shell racine.

## Règles

1. Un dotfile éditable doit vivre dans `~/code/dotfiles` et être lié par Dotbot.
2. Home Manager ne doit pas réintroduire de liens pour les chemins déjà possédés par Dotbot.
3. Les exceptions Home Manager doivent être rares, documentées et ajoutées à l'allowlist de `scripts/check-hm-scope.sh`.
4. Les fichiers racine `~/.zshenv`, `~/.zprofile` et `~/.zshrc` sont possédés par Dotbot; HM ne doit pas les gérer via `home.file`.
5. Les activation hooks HM peuvent rester comme safety net s'ils ne remplacent pas Dotbot comme source de vérité.

## Garde-fou

Le contrôle statique obligatoire est:

```bash
just check-hm-scope
```

Il vérifie:

- l'allowlist `xdg.configFile` dans `nix/home/marigold.nix`;
- l'absence de `home.file` pour les fichiers zsh racine possédés par Dotbot.

## Conséquences

Bénéfices:

- édition directe des dotfiles sans rebuild Home Manager;
- séparation plus claire entre contenu utilisateur et orchestration système;
- régressions HM/Dotbot détectées automatiquement;
- migration plus sûre grâce aux safety nets conservés.

Compromis:

- certains chemins restent dans une allowlist HM et doivent être justifiés;
- Dotbot doit être appliqué lors d'un changement de mapping de dotfiles;
- Home Manager garde quelques activation hooks qui mentionnent Dotbot pour préserver le bootstrap et le rollback.

## Références

- `docs/concepts/infra-vs-dotfiles.md`
- `docs/reference/home-manager-scope.md`
- `scripts/check-hm-scope.sh`
- `nix/home/marigold.nix`
- `~/code/dotfiles/install.conf.yaml`

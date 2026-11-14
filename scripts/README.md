# Scripts de déploiement

Documentation pour les scripts de déploiement et maintenance de l'infrastructure.

Voir le [guide de déploiement](../docs/guides/nix-deployment.md) et le [runbook Mimosa](../hosts/mimosa/runbook.md).

## Quick start

### Rebuild toutes les configurations (sur magnolia)

```bash
# Rebuild tout et met à jour j12zdotcom
./scripts/rebuild-all.sh

# Rebuild tout sans mettre à jour j12zdotcom
./scripts/rebuild-all.sh --skip-site

# Aide
./scripts/rebuild-all.sh --help
```

Ce script construit toutes les configurations NixOS actives (mimosa, dandelion, hawthorn, myosotis) et les rend disponibles via le cache binaire de magnolia. Les déploiements ultérieurs seront beaucoup plus rapides !

## Garde-fou d'identité host

Les hosts NixOS gérés incluent un garde-fou d'activation : un `nixos-rebuild switch`, `test` ou `boot` local échoue si la configuration demandée ne correspond pas au hostname runtime.

Exemple refusé sur `magnolia` :

```bash
sudo nixos-rebuild switch --flake .#myosotis
```

Pour déployer un autre host depuis `magnolia`, utiliser le workflow remote existant :

```bash
./scripts/deploy-all.sh
# ou SSH sur le host cible puis : sudo nixos-rebuild switch --flake .#$(hostname)
```

Les builds non destructifs d'autres hosts restent autorisés, donc `rebuild-all.sh` / alias `ra` peut continuer à construire les configurations distantes avant de switcher uniquement `magnolia`.

### Déployer le site j12zdotcom

Le workflow actuel est dans `.gitea/workflows/deploy.yml` du dépôt `j12zdotcom`. Son README décrit la construction sur Magnolia et l'activation sur Mimosa.

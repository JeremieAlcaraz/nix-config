# Scripts de déploiement

Documentation pour les scripts de déploiement et maintenance de l'infrastructure.

Voir le guide complet: [`../docs/MIMOSA_WEBSERVER_SETUP.md`](../docs/MIMOSA_WEBSERVER_SETUP.md)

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

Ce script construit toutes les configurations NixOS actives (mimosa, whitelily, dandelion, hawthorn, myosotis) et les rend disponibles via le cache binaire de magnolia. Les déploiements ultérieurs seront beaucoup plus rapides !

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

```bash
# Déployer depuis n'importe où
./scripts/deploy-j12zdotcom.sh

# Ou depuis mimosa directement
./scripts/deploy-j12zdotcom.sh --local

# Aide
./scripts/deploy-j12zdotcom.sh --help
```

## GitHub Actions

Le workflow automatique est dans `.github/workflows/deploy-j12zdotcom.yml`.

**Configuration requise** (GitHub Secrets):
- `MIMOSA_SSH_KEY`: Clé SSH privée
- `MIMOSA_HOST`: Host SSH (ex: `jeremie@192.0.2.20`)
- `SSH_KNOWN_HOSTS`: Fingerprint SSH de mimosa

**Déclenchement**:
- Manuel: Actions → Deploy j12zdotcom → Run workflow
- Auto: Configure webhook depuis j12zdotcom repo

Voir [`../docs/MIMOSA_WEBSERVER_SETUP.md`](../docs/MIMOSA_WEBSERVER_SETUP.md) pour plus de détails.

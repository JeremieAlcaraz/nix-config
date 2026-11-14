# Déployer les configurations NixOS

Ce guide décrit le workflow courant des machines NixOS du dépôt. Pour l’identité, le cycle de vie et les particularités d’une machine, consulter d’abord son inventaire et son runbook dans `hosts/<host>/`. L’historique de l’ancien guide est conservé dans Git.

## Principes

Construire les closures NixOS sur **Magnolia** pour alimenter son cache, puis effectuer le switch sur la machine cible. Ne pas lancer d’évaluation ou de build Nix sur Marigold sans autorisation explicite. Le [guide du cache](nix-binary-cache.md) décrit les fichiers de configuration et les vérifications.

Avant une opération, vérifier le host, son runbook, la révision Git souhaitée et les sauvegardes adaptées au changement. Les commandes ci-dessous modifient les systèmes : leur présence dans la documentation n’autorise pas leur exécution.

## Ensemble des machines couvertes par les scripts

Depuis Magnolia, dans `/etc/nixos`, le workflow habituel est :

```bash
sudo ra
sudo da
```

`ra` correspond à [`scripts/rebuild-all.sh`](../../scripts/rebuild-all.sh), et `da` à [`scripts/deploy-all.sh`](../../scripts/deploy-all.sh). Lire leurs options et leur liste de cibles avant emploi : les scripts contiennent une liste explicite et ne couvrent pas nécessairement tous les hosts de l’inventaire.

**Effets à connaître :** `ra` fait un `git reset --hard origin/main` sur Magnolia, met à jour l’input du site par défaut, construit les closures listées, applique Magnolia, puis peut committer et pousser `flake.lock`. L’option `--skip-site` évite la mise à jour du site. `da` ignore les cibles injoignables ; sur chaque cible joignable, il fait aussi un `reset --hard origin/main` avant le switch. Sauvegarder ou intégrer tout changement local à conserver avant de lancer ces scripts.

## Une seule cible

Depuis Magnolia, synchroniser les checkouts sur la révision approuvée, construire `.#nixosConfigurations.<host>.config.system.build.toplevel` sur Magnolia, puis lancer sur la cible `sudo nixos-rebuild switch --flake .#<host>` depuis son checkout synchronisé. La variante de référence figure dans [AGENTS.md](../../AGENTS.md#commandes-courantes). Elle utilise `git reset --hard` : vérifier d’abord les modifications locales et la révision sur les deux machines. Ne pas substituer un switch local sur Magnolia à celui de la cible.

Vérifier ensuite l’état des services concernés et les contrôles du runbook de la machine. Un build réussi ou une machine ignorée par `da` ne prouve pas que le service cible a été déployé correctement.

## Installation et récupération

L’installation dépend du type de machine, de son stockage et de son cycle de vie. Partir de `hosts/<host>/inventory.yaml` et de son runbook, puis consulter au besoin [l’ISO](../../iso/README.md) et [la documentation de restauration](../reference/restore-strategy.md). Ne pas supposer que tous les hosts utilisent les mêmes labels de disque ou les mêmes identifiants initiaux.

## Retour arrière

Suivre le runbook du host et la procédure propre au service avant tout retour arrière. Un rollback de configuration Nix ne restaure pas automatiquement les données ou les schémas migrés. Pour Gitea, suivre explicitement la [SOP de mise à jour et de restauration](gitea-upgrade.md).

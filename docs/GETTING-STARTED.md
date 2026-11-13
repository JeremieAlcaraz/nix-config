# Démarrer avec l’infrastructure

Le [README du dépôt](../README.md) présente l’organisation host-first et les points d’entrée. Identifier d’abord la machine concernée dans `hosts/<host>/inventory.yaml`, puis lire son `README.md` et son runbook lorsqu’il existe.

- Pour modifier une machine NixOS existante : [guide de déploiement NixOS](DEPLOYMENT.md).
- Pour comprendre le cache utilisé par ce workflow : [cache binaire Magnolia](BINARY_CACHE_SETUP.md).
- Pour une installation ou restauration : consulter le runbook du host, puis la [stratégie de restauration](backups/RESTORE-STRATEGY.md) ou la [documentation ISO](../iso/README.md) selon le cas.
- Pour les secrets : [gestion des secrets](SECRETS.md).
- Pour examiner les commandes disponibles : `just --list` à la racine du dépôt.

Les systèmes et méthodes d’installation diffèrent selon les hosts. Ne pas supposer de mot de passe initial, de label de disque ou de procédure de clonage communs à toute la flotte. L’ancien guide est disponible dans l’historique Git.

# Whitelily — archive de déprovisionnement

Whitelily était la VM NixOS `muscari/qemu/102` qui hébergeait n8n, PostgreSQL et leurs backups. Elle a été retirée de la flotte active dans l'issue #609.

Ce dossier n'est plus une configuration déployable :

- aucun attribut `nixosConfigurations.whitelily` n'existe dans le flake ;
- aucun script de build, de déploiement ou de monitoring ne cible Whitelily ;
- la VM Proxmox, le tunnel Cloudflare et l'identité Tailscale ont vocation à être supprimés ;
- les preuves historiques restent dans les documents datés du dépôt.

Le manifest SOPS chiffré est temporairement conservé avec les archives afin de préserver la clé de chiffrement n8n et la capacité de restauration. Tous les anciens credentials d'exécution en ont été retirés ; seule la branche `n8n.encryption_key` subsiste. Il ne doit pas être déchiffré dans des logs ou une issue.

## Conservation

- Dernière archive validée : `n8n_migration_20260720_000046.tar.gz`.
- Checksum SHA-256 : validé le 2026-07-21.
- Extraction : validée le 2026-07-21.
- Import PostgreSQL isolé : validé le 2026-07-21, avec 108 tables, 159 workflows et 143 exécutions.
- Stockage : dossier Google Drive `n8n`.
- Politique prudente : conserver les archives et ce manifest SOPS au minimum jusqu'au **2026-10-20**, puis décider explicitement de leur purge ou conservation longue durée.

Voir [`BACKUP_RESTORE.md`](./BACKUP_RESTORE.md) pour les contrôles réalisés et les règles de sécurité.

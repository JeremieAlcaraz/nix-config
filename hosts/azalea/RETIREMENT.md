# Retrait d'Azalea

Azalea était le CT Daisy 128 dédié au pipeline artefact historique de Content.

## État final

- `svc:content` pointe vers Bluebell sur le port loopback 5174.
- `svc:dev-content` est tombstoné.
- Les workflows Gitea de publication Content et KiwiFS vers Azalea sont inactifs et conservés sous `j12zcontent/docs/workflows/retired/`.
- Le dernier snapshot avant retrait est `41b9e923363e…` dans `rclone:gdrive_capsule:content`.
- Ses 198 fichiers ont été restaurés sous `/var/tmp`, comparés par chemins relatifs et checksums, puis supprimés de la zone temporaire sans remplacer les données actives.
- Le CT a été arrêté gracieusement, Bluebell a été certifié avec Azalea hors ligne, puis le CT et son disque Proxmox ont été supprimés sans purge des backups.

## Ressources préservées

- Le repository Restic et son historique ne sont pas purgés.
- Le manifest SOPS reste versionné parce qu'il contient le matériel nécessaire à une récupération future.
- Les anciennes déclarations et scripts sous `services/content/` restent uniquement comme documentation exécutable de reconstruction et rollback. L’inventaire les représente par un workload archivistique `runtime: none`, sans service actif.
- L'identité Tailscale et la page Notion doivent être nettoyées uniquement après leurs approbations séparées.

## Reconstruction exceptionnelle

Une reconstruction n'est pas un déploiement normal. Elle nécessite une nouvelle approbation de provisioning, la restauration des secrets SOPS, une extraction Restic isolée et une décision explicite sur la destination des données. Elle ne doit jamais reprendre automatiquement `svc:content`, désormais propriété de Bluebell.

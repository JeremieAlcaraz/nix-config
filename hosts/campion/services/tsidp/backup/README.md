# Sauvegarde chiffrée de `tsidp`

Issue : infra `#910`.

## Contrat

`/var/lib/tsidp` contient l'identité tailnet `crocus-idp`, son certificat, la
clé de signature OIDC (`oidc-key.json`) et les clients OIDC
(`oidc-funnel-clients.json`). Ces données sont sauvegardées dans un dépôt Restic
chiffré dédié :

```text
rclone:gdrive_capsule:tsidp
```

Le service n'est pas arrêté : `tsidp-prepare-backup-source` copie l'état dans
`/var/lib/tsidp-backup/source` et recommence la copie tant que les empreintes ne
sont pas identiques avant et après. Il écrit ensuite `SHA256SUMS`. Les journaux
`tailscaled.log*` sont exclus.

- service : `tsidp-restic-backup.service` ;
- timer : `tsidp-restic-backup.timer`, tous les jours à `03:40 UTC`, avec
  jusqu'à 10 min de décalage ;
- rétention : 7 quotidiennes, 4 hebdomadaires, 6 mensuelles ;
- hôte et tags Restic : `campion`, `tsidp`.

## Secrets

- mot de passe du dépôt : 1Password, coffre `Personal`, item
  `campion-tsidp-restic-password`, source durable unique ; copie runtime
  `/root/.config/restic/password` (`0600`) ;
- remote `gdrive_capsule` : rendu depuis `hosts/daisy/secrets/daisy.yaml`
  (SOPS) vers `/root/.config/rclone/rclone.conf` (`0600`).

Aucune valeur n'est affichée, journalisée ni versionnée.

## Commandes

```bash
just campion-backup-setup                                     # dry-run
just campion-backup-setup apply TSIDP-BACKUP-CAMPION          # dans la session tmux 1Password
just campion-backup-now TSIDP-BACKUP-NOW-CAMPION
just campion-restore-smoke apply TSIDP-RESTORE-SMOKE-CAMPION
just campion-backup-check
```

Le setup n'active jamais le timer. Celui-ci ne s'active qu'après une sauvegarde
réelle, un `restic check` complet et un test de restauration isolé réussis.

## Restauration

Le test de restauration écrit sous `/var/tmp/tsidp-restore-smoke.*`, vérifie
chaque empreinte et chaque JSON, puis supprime la copie en clair. Il ne démarre
**jamais** l'identité restaurée.

Restauration réelle (opération séparée, après accord) :

1. vérifier qu'aucun autre nœud `crocus-idp` n'est connecté au tailnet : **ne
   jamais faire tourner deux copies de la même identité** ;
2. arrêter `campion-tsidp`, conserver l'actuel `/var/lib/tsidp` pour retour
   arrière ;
3. restaurer le snapshot choisi, copier `state/` vers `/var/lib/tsidp`,
   `chown -R campion-tsidp:campion-tsidp`, `chmod 0700` ;
4. démarrer le service puis vérifier la découverte OIDC et la connexion Crocus.

Si l'identité Tailscale a été supprimée de la console, la restauration ne suffit
pas : refaire l'enrôlement documenté dans le [runbook du service](../README.md).
Les clients OIDC et la clé de signature restaurés restent alors valides.

# Runbook — Mimosa

Mimosa is the NixOS web VM on Iris and owns the J12Z website under `services/j12zdotcom/`.

## Read-only checks

```bash
just host-check mimosa
nix flake check --no-build
```

## Deployment

Build the Mimosa closure on Magnolia, then switch on Mimosa using `nixos-rebuild switch --flake .#mimosa` so the closure substitutes from Magnolia's cache. See `docs/MIMOSA_WEBSERVER_SETUP.md` for application details.

The first deployment of the editorial fast-release boundary also requires the dedicated Cloudflare Cache Purge token and zone ID in the Mimosa SOPS manifest. After that one normal NixOS switch, content-only activation and rollback do not rebuild NixOS or restart Astro, Core or SurrealDB.

## Editorial static releases

The full validation, upload, activation, status and rollback procedure is documented in [`services/j12zdotcom/README.md`](./services/j12zdotcom/README.md).

Read-only status:

```bash
ssh mimosa 'sudo j12z-content-release status --root /var/lib/j12zdotcom-content-releases'
```

Activation and rollback are explicit runtime mutations and must use the declared systemd units; never replace `current` manually.

## Backup et restauration SurrealDB

La base `j12zdotcom` reste colocalisée sur Mimosa et n'écoute que sur `127.0.0.1:8000`. Un export logique cohérent est sauvegardé chaque jour par Restic dans `rclone:gdrive_crocus:mimosa-j12zdotcom-surrealdb`.

Contrôles non destructifs :

```bash
ssh mimosa 'systemctl list-timers "j12zdotcom-surrealdb-restic-*" --all --no-pager'
ssh mimosa 'sudo journalctl -u j12zdotcom-surrealdb-restic-backup.service -n 100 --no-pager'
ssh mimosa 'sudo systemctl start j12zdotcom-surrealdb-restic-check.service'
ssh mimosa 'sudo j12zdotcom-surrealdb-restic-restore-smoke'
```

Le smoke test restaure le dernier snapshot dans un répertoire temporaire, démarre une instance SurrealDB en mémoire sur `127.0.0.1:8099`, importe l'export et vérifie les tables. Il ne modifie jamais la base de production.

Rétention : 7 snapshots quotidiens, 4 hebdomadaires et 6 mensuels. Voir [`../../docs/backups/RESTORE-STRATEGY.md`](../../docs/backups/RESTORE-STRATEGY.md) pour la procédure de reprise.

## Recovery

Bootstrap with `.#mimosa-bootstrap` only when required, deploy the full Mimosa closure, restore secrets through SOPS, restore the latest coherent SurrealDB export before starting the application when production data is lost, then verify the web endpoints. VM creation, boot, destructive data restoration and DNS changes require separate approval.

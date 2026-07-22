# Gitea

Dandelion runs Gitea and PostgreSQL as native NixOS services. Actions execution moved to the isolated Tulip host runner under issue #626, so this directory now owns only Gitea, backup modules and custom templates/assets. Persistent data lives under `/var/lib/gitea`; restoration follows the repository backup strategy.

Backup ownership:

- `gitea-restic-backup.nix` and `scripts/gitea-restic-*.sh`: portable target pipeline, coherent PostgreSQL/filesystem snapshots and restore smoke test;
- `gitea-backup.nix`: historical tar archive pipeline retained only during the Restic canary.

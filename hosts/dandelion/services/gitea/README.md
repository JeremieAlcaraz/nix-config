# Gitea

Dandelion runs Gitea as a NixOS service. This directory owns the Gitea runner, backup modules, custom templates/assets and runner configuration. Persistent data lives under `/var/lib/gitea`; restoration follows the repository backup strategy.

Backup ownership:

- `gitea-restic-backup.nix` and `scripts/gitea-restic-*.sh`: portable target pipeline, coherent PostgreSQL/filesystem snapshots and restore smoke test;
- `gitea-backup.nix`: historical tar archive pipeline retained only during the Restic canary.

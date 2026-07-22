# Gitea

Dandelion runs Gitea as a NixOS service. This directory owns the Gitea runner, backup module, custom templates/assets and runner configuration. Persistent data lives under `/var/lib/gitea`; restoration follows the repository backup strategy.

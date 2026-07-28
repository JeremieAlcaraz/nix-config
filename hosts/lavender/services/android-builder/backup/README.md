# Android builder recovery

Lavender contains no authoritative application data.

The following paths are disposable and rebuilt on demand:

- `/nix/store`
- `/var/lib/android-builder/caches`
- `/var/lib/android-builder/workspaces`
- `/var/lib/android-builder/runner-work`

Build artifacts must be copied back to Marigold or uploaded to Gitea. Runner registration is recreated from a fresh runtime token. For that reason the inventory uses `declarative-rebuild` rather than a data backup.

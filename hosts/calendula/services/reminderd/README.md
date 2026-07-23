# Reminderd

Personal reminder daemon listening on port `8787`, with application state under `/opt/reminderd`. The systemd declaration, safe environment example and encrypted backup contract are owned by this workload. Deployment remains driven by the host scripts and runbook.

The backup implementation is documented in [`backup/README.md`](backup/README.md). It creates a coherent SQLite copy and sends it through Restic to `rclone:gdrive_crocus:calendula-reminderd`.

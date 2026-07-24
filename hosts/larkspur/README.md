# larkspur

CT 118 on `crocus`: Matrix homeserver and federation endpoint. Former hostname: `matrix-core`.

## Runtime state

Larkspur runs Tuwunel v1.8.0, an nginx TLS proxy and Element Web through nerdctl, with persistent state under `/opt/matrix/matrix-core`. The RocksDB database (including the server signing identity), uploaded media, the three bridge appservice registrations, runtime env/admin session and TLS material are declared in `inventory.yaml`.

## Backup

The target repository is `rclone:gdrive_crocus:larkspur-matrix-core` under the canonical Google Drive Backups folder, with 7 daily recovery points. Staging pauses only the Tuwunel container for a bounded copy, then unpauses it before upload. `backup.configured` remains `false` until a real snapshot, full check, isolated restore and active timer are proved under #633.

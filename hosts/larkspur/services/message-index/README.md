# Message index

Read-only index of every bridged conversation (Instagram, Messenger, Google Messages) on Larkspur.
Code, timer units and usage live in the Matrix runtime repository: `~/code/matrix/tools/message-index/`
(issue matrix#25).

- **Runtime**: `matrix-message-index.timer` (every 5 minutes) starts the oneshot
  `matrix-message-index.service`, which runs `/opt/matrix/matrix-core/message-index/indexer.py`.
- **Access**: the dedicated non-admin Matrix account `@archivist`, through the local Tuwunel
  Client-Server API (`127.0.0.1:8008`). Bridge bots only invite it into new portals; bridges never
  relay its messages because it holds no bridge login.
- **Data**: `/opt/matrix/matrix-core/data/message-index/index.db` (SQLite, 0600). Derived data,
  deliberately excluded from the Restic backup: it is rebuilt from the homeserver with
  `TS_IP=larkspur just message-index-run --full` (from `~/code/matrix/matrix-core`).
- **Credentials**: session token `/opt/matrix/matrix-core/data/archivist-session.json` (0600,
  not backed up); password in 1Password `matrix-archivist` (vault Personal). After a restore, run
  `op read op://Personal/matrix-archivist/password | TS_IP=larkspur just archivist-register`.
- **Install / update**: `TS_IP=larkspur just message-index-install`. Search:
  `just messages <name> [--text …] [--unanswered] [--links]`.

Known limit: bridges with `kick_matrix_users: true` remove `@archivist` from group portals; those
rooms keep their indexed history but stop updating.

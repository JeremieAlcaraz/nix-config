# Gitea staging workload

This temporary workload runs native Gitea and PostgreSQL services in the NixOS LXC `dandelion-stage`.

Safety contract:

- staging hostname and Tailscale identity only;
- no `svc:gitea` advertisement;
- Gitea Actions disabled;
- mail disabled;
- cron and mirrors disabled;
- no production backup timer;
- production data enters only through the reviewed Restic restore flow in #623.

Runtime secrets are transferred by file only and never committed. They are used for Tailscale bootstrap and Restic restore; the final canonical SOPS/age state is transferred only during the explicitly approved #624 identity cutover.

# MimiMacro on Petunia

Petunia is the durable private host and current production owner of the MimiMacro Hub. Heather no longer contains a MimiMacro runtime.

The application repository contains the canonical functional architecture, including ASCII and Mermaid diagrams and the process for connecting another application: [`docs/ARCHITECTURE-ACTUELLE.md`](https://host.tailnet.example/jeremiealcaraz/mimimacro/src/branch/main/docs/ARCHITECTURE-ACTUELLE.md).

## Runtime

- native Go binary supervised by `mimimacro.service`;
- dedicated `mimimacro` Unix user;
- loopback listener `127.0.0.1:7331`;
- immutable binary and checks under `/opt/mimimacro`;
- configuration and root-only API token under `/etc/mimimacro`;
- durable state under `/var/lib/mimimacro`;
- no Playwright runner and no active AI provider.

## Repository-only plans

```bash
./install-token.sh dry-run
./migrate-state.sh dry-run
./deploy-runtime.sh dry-run
```

Each apply mode requires its own exact approval. See [`migration/README.md`](migration/README.md).

## State and secrets

The portable state bundle includes recipes, bindings, history, runs, archive and consumer configuration. It excludes `/var/lib/mimimacro/destinations` and `/etc/mimimacro/api-token`; those credentials use separate secret channels.

The encrypted Restic backup is configured and scheduled daily. Repository initialization, full pack verification and an isolated restore smoke test have passed. Petunia is the sole owner of `svc:mimimacro`; the stable endpoint resolves to Petunia and survives a full container reboot.

## Validation

```bash
just host-check petunia
```

The stable user-facing URL is `https://host.tailnet.example`. Validation covers the runtime, publication, encrypted backup and accepted idempotent MimiHome replay.

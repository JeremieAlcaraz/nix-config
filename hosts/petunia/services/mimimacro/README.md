# MimiMacro on Petunia

Petunia is the durable private host for the MimiMacro Hub validated temporarily on Heather.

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

Backup remains `configured: false` until a restore smoke test is completed on Petunia. The host must not own `svc:mimimacro` before loopback runtime, restored state and rollback checks pass.

## Validation

```bash
just host-check petunia
```

The stable user-facing URL remains `https://host.tailnet.example` after the later service cutover.

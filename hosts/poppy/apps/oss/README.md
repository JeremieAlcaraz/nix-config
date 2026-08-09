# Legacy OSS Observatory path

OSS Observatory no longer runs on Poppy. This directory is retained only as
historical/rollback evidence and must not be changed for production deploys.

The canonical production declaration is:

```text
hosts/cosmos/services/oss/
```

Use:

```bash
just oss-deploy
```

That command is intentionally locked to CT `cosmos` on Daisy.

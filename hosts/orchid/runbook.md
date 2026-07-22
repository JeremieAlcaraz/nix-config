# Runbook — Orchid

Orchid is an externally managed Android device. Termux, patches, captured facts and automation scripts are stored in this host directory; workload ownership is recorded under `services/android-automation/`.

## Read-only checks

```bash
just orchid-check
```

The check must not install packages, apply patches or change device state.

## Operations and recovery

Follow `README.md` and `docs/` for the device-specific workflow. Treat package installation, Termux changes and patch application as explicit runtime operations. Rebuild from documented facts and scripts rather than adding artificial Nix configuration.

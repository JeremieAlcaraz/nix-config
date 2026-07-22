# Runbook — Myosotis

Myosotis is the NixOS monitoring VM on Crocus. Monitoring declarations and dashboards are owned by `services/monitoring/`.

## Read-only checks

```bash
just host-check myosotis
nix flake check --no-build
```

## Deployment

Build the Myosotis closure on Magnolia and switch on Myosotis through the cache-first deployment workflow. Dashboard assets must remain colocated with the monitoring workload.

## Recovery

Recreate from the declared Verbena template only with explicit approval, deploy the NixOS closure, restore SOPS material and monitoring state where required, then verify dashboards and scrape targets read-only.

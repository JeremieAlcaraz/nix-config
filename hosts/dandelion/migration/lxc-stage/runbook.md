# Runbook — Dandelion stage

## Purpose

Operate the temporary NixOS LXC used for Gitea restore validation. This host is not production and must never own the canonical Dandelion identity or `svc:gitea` while VM 105 remains active.

## Repository contract

- inventory: `hosts/dandelion-stage/inventory.yaml`;
- NixOS config: `hosts/dandelion-stage/configuration.nix`;
- image output: `nixosConfigurations.dandelion-stage.config.system.build.tarball`;
- target: Daisy CT134;
- restore/cutover contract: `hosts/dandelion/migration/cutover-contract.json` (retired design document: `git show 5c6c55cc:docs/plans/GITEA-LXC-IDENTITY-CUTOVER.md`).

## Build without runtime mutation

Run on Magnolia through the repository workflow:

```bash
ssh magnolia 'cd /etc/nixos && nix build .#nixosConfigurations.dandelion-stage.config.system.build.tarball'
```

Building the tarball does not create or modify a CT.

## Provisioning gate

Do not provision until #622 has three successful automatic Restic runs and reviewed evidence exists in a local file containing exactly:

```text
three-automatic-restic-runs-verified
```

Review the plan:

```bash
just host-provision dandelion-stage
```

The later explicitly approved apply requires:

```bash
DANDELION_STAGE_CONFIRM=dandelion-stage:134 \
DANDELION_STAGE_RESTIC_GATE_FILE=/secure/issue-622.gate \
LXC_TAILSCALE_AUTHKEY_FILE=/secure/dandelion-stage-authkey \
just host-provision dandelion-stage apply
```

The script builds on Magnolia, uploads the NixOS LXC tarball to Daisy, creates CT134, adds TUN, starts the temporary Tailscale identity and clones the infra repository. It never receives the canonical Tailscale state, SSH host keys or Dandelion age key.

## Apply

```bash
just host-apply dandelion-stage
DANDELION_STAGE_APPLY_CONFIRM=dandelion-stage:134 just host-apply dandelion-stage apply
```

The apply follows the cache-first pattern: build on Magnolia, then switch on the target. It refuses a target that is not named `dandelion-stage`.

## Check

```bash
just host-check dandelion-stage
```

The check is read-only and validates:

- Proxmox placement/resources/protection;
- temporary Linux and Tailscale identities;
- native PostgreSQL and Gitea services;
- Gitea HTTP API;
- no failed units;
- no `svc:gitea` publication;
- staging safety marker.

## Restore handoff

#623 supplies Restic/rclone secret files at runtime and performs the isolated restore. No production secret is committed here. Before restoring production data, keep Gitea stopped or external effects disabled according to the cutover contract.

## Rollback and destruction

Stopping or deleting CT134 is not automated. Any runtime rollback or destruction requires explicit approval. The canonical VM 105 remains untouched by #621.

# Gitea standard runner migration — issue #626

## Decision

Reuse the dedicated Tulip CT as a native host-mode runner for both `large-runner` and `ubuntu-latest`.

Tulip already provides the required isolation boundary, 4 vCPU, 12 GiB RAM, a 96 GiB root filesystem and `capacity: 1`. It remains free of Docker and Podman because nested OCI daemons in this unprivileged LXC previously reproduced dangerous `crun` D-state stalls on Daisy.

The existing `daisy-large-runner` registration advertises three labels:

- `large-runner:host` for existing opt-in heavy jobs;
- `ubuntu-latest:host` for the standard queue;
- `standard-runner-canary:host` for deterministic migration tests while Dandelion remains online.

Image-release workflows use rootful Buildah with the `vfs` storage driver and `chroot` isolation. No persistent Docker, Podman or BuildKit daemon is introduced.

## Inventory evidence

The read-only Gitea API audit covered 96 non-archived, non-mirror repositories. It found 25 `ubuntu-latest` workflows across 10 repositories.

| Repository | Workflows | Classification |
|---|---:|---|
| `brand` | 1 | image release; migrate Docker Buildx to Buildah/Skopeo |
| `imagia` | 1 | image release; migrate Docker Buildx to Buildah/Skopeo |
| `infra` | 7 | shell/network/inventory/deployment checks; host compatible |
| `inspiration` | 3 | two shell canaries plus image release; migrate image release to Buildah/Skopeo |
| `j12z-content-infra` | 1 | image release; migrate classic Docker build to Buildah/Skopeo |
| `j12z-content-os` | 1 | image release; migrate classic Docker build to Buildah/Skopeo |
| `j12zcontent` | 1 | package installation and native build; host compatible |
| `j12zdotcom` | 8 | shell, SSH and remote Magnolia deployment; host compatible |
| `memos` | 1 | already uses Buildah/Skopeo with `vfs` and `chroot` |
| `oss-observatory` | 1 | already uses Buildah/Skopeo with `vfs` and `chroot` |

Seven workflows build OCI images: five required migration from Docker, while Memos and OSS Observatory already followed the Tulip-safe Buildah pattern.

Manual checkout URLs using `host.containers.internal` are replaced with the canonical Dandelion Tailscale DNS name because host-mode jobs do not run inside the old Podman network namespace.

## Declared standard host baseline

`hosts/tulip/services/gitea-large-runner/runner-packages.txt` declares the packages required by the audited workflows:

- Git, curl, jq, ripgrep and OpenSSH;
- Node.js/npm and Python;
- Nix with `nix-command` and flakes;
- Buildah and Skopeo;
- ShellCheck, sudo, rsync, unzip and zip.

The Nix sandbox is disabled inside the already isolated unprivileged CT boundary. Docker and Podman remain absent.

## Cutover sequence

1. Deploy package and label convergence to Tulip.
2. Run `standard-runner-canary` and confirm host identity, tooling, checkout, Nix and a local Buildah build.
3. Validate a representative non-OCI `ubuntu-latest` workflow.
4. Validate the migrated Buildah release workflow without changing application production state unless its normal release trigger is explicitly used.
5. Disable `dandelion-runner` only after Tulip is online, idle and proven.
6. Confirm no queued Actions job remains.
7. Remove the Dandelion runner module and Podman storage in a separate, reviewable commit after measuring the reclaimable space.

## Rollback

- Tulip label convergence keeps timestamped mode-0700 copies of `runner.env` and `.runner`.
- A failed runner restart automatically restores the previous files and restarts the former registration.
- Until final cutover, `dandelion-runner` remains registered and online.
- After cutover, re-enable `podman-gitea-runner.service` on Dandelion if a canary exposes a blocking incompatibility.

## Production validation

- Actions run `5589` validated the existing `large-runner` label on Tulip.
- Actions run `5591` validated both the deterministic canary label and the real `ubuntu-latest` label on Tulip.
- A real Brand `Containerfile` completed locally with Buildah `vfs/chroot`; the temporary image and workspace were removed afterward.
- A later ordinary `poppy-auto-deploy-release` job completed successfully through `ubuntu-latest` on `daisy-large-runner`.
- The Dandelion runner declaration was removed through the Magnolia cache-first deployment flow while Gitea, PostgreSQL and both backup timers remained active.
- After explicit approval, two orphaned BuildKit scopes and their mounts were stopped before `/var/lib/containers` was deleted. Available root-disk space increased from about 21 GiB to 47 GiB, reclaiming approximately 27 GiB.

## Expected result

- Gitea/PostgreSQL no longer share CPU, memory, I/O and 27 GiB of Podman state with Actions jobs.
- The future Dandelion LXC remains free of nested container runtimes.
- Standard and heavy queues share one bounded, dedicated runner with capacity one.
- OCI builds remain reproducible without a privileged daemon.

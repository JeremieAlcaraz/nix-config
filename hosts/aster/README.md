# aster

`aster` is CT `112` on `crocus`. The inventory declares `aster` as its hostname; a read-only SSH check during the 2026-11-13 documentation audit also returned `aster`. `ai-lxc` is its historical name.

## Why it exists

`aster` is a long-lived Tailscale worker for AI agents, browser/headless automation, and remote Pi tasks. The separate `pi-dev-pilot` workload is described in its [contract](services/pi-dev-pilot/README.md).

Long-lived means the CT itself stays provisioned, reachable and pre-warmed over Tailscale. It is not recreated for every job. Task state, however, must be ephemeral: each long pi task should run in its own workspace, return artifacts to `marigold`, then clean up.

```txt
marigold
  -> launches a long pi task
aster
  -> creates an isolated task workspace
  -> receives only needed context
  -> runs pi until completion
  -> returns artifacts/logs/results
  -> cleans the workspace
```

## Historical state

Observed on 2026-05-25; the names and versions below are not a current-state check:

- CTID: `112`
- Current hostname: `ai-lxc`
- Target hostname: `aster`
- LAN IPv4: `192.0.2.10`
- Tailscale IPv4: `192.0.2.20`
- MagicDNS: `host.tailnet.example`
- Required baseline present: Chromium, Xvfb, Neovim, tmux, Python, Tailscale
- Pi-worker prerequisites present after #218: git, ripgrep, Node.js, npm, rsync, curl, tar, unzip
- pi installed after #219 under `/opt/pi` from local pi-mono release tarballs
- Node runtime for pi installed under `/opt/node-v22.19.0-linux-x64`

## Declarative files

- `scripts/apply.sh` is the canonical dry-run-by-default convergence entrypoint combining package, Pi, runtime/auth, runs-directory and health-check phases.
- `scripts/bootstrap-prereqs.sh` installs the system packages needed before pi itself is installed.
- `scripts/install-pi-release.sh` builds local pi tarballs from `marigold:~/code/pi-mono` and installs them on `aster`.
- `scripts/sync-pi-runtime.sh` synchronizes the curated pi runtime from `marigold:~/.pi/agent` and `marigold:~/code/agents` to `aster`.
- `scripts/pi-task-run.sh` starts, inspects, collects, and cleans detached pi task runs on `aster`.
- `scripts/check.sh` verifies the current worker baseline, pi-worker prerequisites, pi CLI install, and synced runtime.

## Role boundaries

`aster` is not a production service host. Allowed long-lived services are system-level services required for access and operation, such as SSH and Tailscale.

A pi warm mode may be added later if documented in #222, but it must remain an execution optimization, not a production service boundary.

## Secrets policy

See `secrets-policy.md`.

`aster` is a trusted worker: it may hold broad credentials when that is useful. The guardrails are operational rather than strict least-privilege:

- real secrets live outside the repo, on `aster`;
- durable worker secrets are listed by name/purpose/revocation path, never by value;
- temporary task secrets live in one run workspace and are removed during cleanup;
- artifact collection is allowlisted and scanned before being copied back to `marigold`.

Repo examples:

- `pi-worker.env.example` documents the expected durable worker environment;
- `secrets-manifest.example.md` documents how to track revocation/rotation without storing values.

## Pi direction

Implemented:

- #220: sync curated pi runtime/auth from `marigold:~/code/agents/` during bootstrap/update, not every launch;
- #221: secrets strategy for pi on `aster`;
- #223: orchestrate detached long pi tasks from `marigold` with artifact collection and cleanup.

Future work is tracked in:

- #222: optionally add pi warm mode.

## MimiRemind consumer

Aster représente le consommateur stable `pi-worker`. La synchronisation exige exactement une extension `harness/pi/extensions/pi-mimiremind`, refuse l’ancien nom `harness/pi/extensions/reminderd` et le dossier racine `extensions/` et continue d’exclure tous les `.env` et secrets. Les tâches orchestrées utilisent `https://host.tailnet.example` ; le token reste uniquement dans `/etc/pi-worker/mimiremind.env`, installé par `scripts/install-mimiremind-credential.sh`, et ne doit jamais être collecté avec les artefacts.

La topologie et les contrôles complets sont documentés dans [`../../docs/reference/mimiremind-consumers.md`](../../docs/reference/mimiremind-consumers.md).

## OSS Observatory weekly refresh

The GitHub stars enrichment run used by OSS Observatory is refreshed weekly on `aster` with a systemd timer installed from this repo:

```bash
just aster-github-stars-weekly-install
just aster-github-stars-weekly-status
```

This timer only refreshes and resumes the existing run workspace on `aster`. The local OSS Observatory app performs its own delayed sync/import later.

## Avahi/mDNS

Avahi is currently observed on the CT, but it is not part of the required baseline. Tailscale/MagicDNS is the preferred access path. Avahi can be ignored or removed in a later cleanup task if it remains unused.

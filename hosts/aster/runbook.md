# Runbook — aster

`aster` is CT `112`, formerly named `ai-lxc`, used as a long-lived Tailscale worker with ephemeral per-task workspaces.

## Ressources pour les transcriptions locales

Depuis le 17 novembre 2026, Aster dispose de 2 cœurs et 4096 Mio de RAM
(`spec.resources` dans `inventory.yaml`). Le plafond précédent de 2048 Mio
provoquait un arrêt OOM au chargement de Faster Whisper Large V3 Turbo.
Les 2048 Mio de swap déclarés ne fournissent aucune marge lorsque Crocus
ne possède pas de swap actif.

L'ajustement dédié de la RAM, après vérification de la capacité de Crocus et
accord de l'utilisateur, est `ssh crocus 'pct set 112 --memory 4096'`.
Vérifier la prise en compte sans redémarrage :
`ssh crocus 'cat /sys/fs/cgroup/lxc/112/memory.max'` doit retourner
`4294967296`. Ne pas relancer l'ensemble du bootstrap Pi pour cette opération.
Un retour à 2048 Mio nécessite d'abord l'arrêt du traitement lourd et une
consommation mémoire inférieure à ce plafond ; jamais de réduction automatique
pendant le calcul. Les résultats de transcription restent dans les dossiers de
jobs privés, hors Git et Notion.

## Démarrage Proxmox

`spec.lxc.onboot: true` déclare le démarrage automatique. Vérification :
`just guest-onboot aster check`. Convergence autorisée :
`just guest-onboot aster apply aster:112` (aucun redémarrage).

## Pilote TUIOS / MimiRelation

Le workload `pi-dev-pilot` est déclaré séparément dans l'inventaire et détaillé
[dans son contrat](services/pi-dev-pilot/README.md). Il réutilise le runtime Pi
existant avec un profil minimal isolé, sans synchroniser les extensions personnelles.

```sh
just aster-dev-pilot             # dry-run offline
just aster-dev-pilot apply       # convergence explicite
just aster-dev-pilot check
just aster-dev-pilot smoke       # modèle réel, outils de lecture seulement
just aster-dev-pilot start
```

Depuis Marigold : `tuios attach --host aster mimirelation-pilot`.
Ce pilote est jetable et non sauvegardé ; il ne remplace pas le checkout
Marigold et ne livre rien à Jasmine. Le daemon natif TUIOS est géré par son CLI,
sans unité systemd ; après reboot il faut reprendre explicitement Pi.

## Tailscale et relais tuios-open

TUIOS joint Aster par l’alias `aster-tuios` (`hosts/aster/ssh-config`, inclus par
dotfiles `ssh/config`, `addr` de `[hosts.aster]`). Son `RemoteForward` relie
`/root/.cache/tuios-open.sock` au relais du Mac : ⏎ dans `urls` ouvre le lien
sur le Mac ([relais](../marigold/services/tuios-open/README.md)). Popups :
`just tuios-tools install aster` puis `check aster`.

Ce transfert de socket passe par Tailscale SSH : il faut **Tailscale ≥ 1.104.4**
(transfert de socket Unix apparu en 1.98 ; 1.104.4 corrige TS-2026-014 à 017).
1.96.4 refusait le tunnel (« remote port forwarding failed »).

Mise à jour : paquet apt du dépôt officiel `stable/debian trixie`, lancée par
l’hyperviseur pour ne pas être coupée au redémarrage de `tailscaled` (qui coupe
les connexions SSH Tailscale ; le daemon TUIOS, détaché, et ses sessions
survivent, le Mac se reconnecte) :

```sh
ssh crocus 'pct exec 112 -- sh -c "apt-get update && apt-get install -y --only-upgrade tailscale=<version> && tailscale version"'
```

Passé de 1.96.4 à 1.104.5 le 5 novembre 2026 : même IP, `RunSSH` conservé,
daemon TUIOS intact, socket transféré joignable et refus d’un non-lien vérifié.

## Inspect

```bash
ssh crocus 'pct status 112; pct exec 112 -- tailscale status --self'
hosts/aster/scripts/check.sh
```

The check is read-only. It verifies the current worker baseline, pi-worker prerequisites, and pi CLI install.

## Required baseline

- CT is running.
- Tailscale self identity is available.
- Chromium is installed.
- Xvfb is installed.
- Neovim is installed.
- tmux is installed.
- Python is installed.
- git is installed.
- ripgrep / `rg` is installed.
- Node.js is installed.
- npm is installed.
- rsync is installed.
- curl is installed.
- tar/unzip are installed.
- The worker's Node `22.19.0` remains under `/opt/node-v22.19.0-linux-x64` for its existing tooling.
- The standard Pi CLI and its own pinned Node are installed by `ops/pi`; `/usr/local/bin/pi --version` returns `1.4.0`.

## Reconstruct or converge the worker

The canonical host apply entrypoint composes package bootstrap, local Pi installation, curated runtime/auth sync, runs-directory creation and the final read-only health check:

```bash
just aster-apply
just aster-apply apply
```

The default is an offline dry-run and opens no SSH connection. `apply` mutates only the selected Aster CT (`ASTER_CTID`, default `112`) on `ASTER_CROCUS_HOST` (default `crocus`). For certification or other isolated reconstruction, `ASTER_AUTH_SOURCE_DIR` may point to a reviewed synthetic auth directory; production defaults to the local Pi harness auth source.

Aster is a linked clone of stopped Seedling template CT106 on Crocus. Creating or replacing production CT112 remains a separate explicitly approved Proxmox operation; never run the apply entrypoint against an absent or ambiguous CT.

## Bootstrap prerequisites

Run from the infra repo on `marigold`:

```bash
hosts/aster/scripts/bootstrap-prereqs.sh
```

The script is idempotent. It only installs the baseline packages needed before pi itself is installed. It does not install pi, sync `~/code/agents`, configure secrets, rename the host, or add production services.

## Install or update pi release

For the current standard installation use `just pi plan`, `just pi apply aster`, then `just pi check aster`. The legacy procedure below installs a separate `/opt/pi`; it does not update the active standard launcher.

Legacy procedure, run from the infra repo on `marigold`:

```bash
hosts/aster/scripts/install-pi-release.sh
```

The script:

1. creates a detached temporary Git worktree at the selected `ASTER_PI_SOURCE_COMMIT` (default: current Pi `HEAD`), compiles the four packages from the generated catalogs already committed at that revision, and packs them with lifecycle scripts disabled;
2. never runs the live model-catalog generators or mutates the primary `~/code/pi-mono` checkout;
3. copies the generated package tarballs through `crocus` into CT `112`;
4. ensures Node `22.19.0` Linux x64 exists under `/opt/node-v22.19.0-linux-x64`;
5. creates a fresh isolated npm install under `/opt/pi.new`;
6. validates the CLI;
7. atomically moves the previous `/opt/pi` to `/opt/pi.previous` and promotes the new install to `/opt/pi`.

Why npm tarballs instead of the Bun binary: `marigold` and `aster` are different platforms, while the isolated npm install can run on `aster` with the Linux Node runtime.

## Sync pi runtime from marigold

Run from the infra repo on `marigold` whenever harness config, auth, MCP, extensions, packages, prompts, skills or subagents should be refreshed on `aster`:

```bash
hosts/aster/scripts/sync-pi-runtime.sh
```

Preview first when useful:

```bash
hosts/aster/scripts/sync-pi-runtime.sh --dry-run
```

The script copies only these curated `~/code/agents` subtrees:

```txt
harness/pi/  # includes extensions, packages, prompts and subagents
mcp/
skills/
packages/
```

Runtime destination:

```txt
/srv/pi-worker/runtime/agents/
```

Auth/MCP OAuth destination:

```txt
/etc/pi-worker/pi-harness/auth.json
/etc/pi-worker/pi-harness/mcp-oauth/
```

The remote harness exposes auth through symlinks:

```txt
/srv/pi-worker/runtime/agents/harness/pi/auth.json -> /etc/pi-worker/pi-harness/auth.json
/srv/pi-worker/runtime/agents/harness/pi/mcp-oauth -> /etc/pi-worker/pi-harness/mcp-oauth
```

This keeps `aster` aligned with `marigold` logins without copying all of `~/code/agents` or mixing auth into the runtime tree.

## Run detached pi tasks

The first supported long-running use case is GitHub starred repository enrichment from:

```txt
~/tries/2026-03-10-fetch-github-gold-stars
```

Start a smoke run from `marigold`:

```bash
just aster-github-stars-smoke
```

Start the long run:

```bash
just aster-github-stars-start
```

The command prints a run id, for example:

```txt
github-stars-20260526-155432
```

Use that id for operations:

```bash
just aster-task-list
just aster-task-status <run-id>
just aster-task-logs <run-id>
just aster-task-refresh <run-id>
just aster-task-resume <run-id>
just aster-task-review <run-id>
just aster-task-collect <run-id>
just aster-task-clean <run-id>
```

Underlying script:

```bash
hosts/aster/scripts/pi-task-run.sh start --project ~/tries/2026-03-10-fetch-github-gold-stars --name github-stars
hosts/aster/scripts/pi-task-run.sh list
hosts/aster/scripts/pi-task-run.sh status <run-id>
hosts/aster/scripts/pi-task-run.sh logs <run-id>
hosts/aster/scripts/pi-task-run.sh refresh <run-id>
hosts/aster/scripts/pi-task-run.sh resume <run-id>
hosts/aster/scripts/pi-task-run.sh review <run-id>
hosts/aster/scripts/pi-task-run.sh collect <run-id>
hosts/aster/scripts/pi-task-run.sh clean <run-id>
```

Each run uses:

```txt
/srv/pi-worker/runs/<run-id>/
  input/
  work/
  artifacts/
  logs/
  .env
```

For the GitHub stars project, the script copies `.cache/star-enrichment/` with the project so progress is preserved. It excludes `.git/`, `node_modules/`, `.env`, and generated/transient local state. `GITHUB_CLASSIC_TOKEN` is read from `gh auth token` on `marigold` and written only to the run-local `.env` on `aster`; this file is never collected.

Collection writes to:

```txt
/tmp/aster-runs/<run-id>/
```

Allowed collection paths are logs, artifacts, `work/.cache/star-enrichment/{state.json,results.jsonl,errors.jsonl}`, and `work/output/`. The collect command refuses symlinks and scans for obvious secret patterns before transfer.

If a run stops because of quota, reboot, crash, or a transient API failure, resume the same workspace rather than starting from scratch:

```bash
just aster-task-resume <run-id>
```

The project worker runs with `--resume`, so entries left in `processing` are reset to `pending` on startup and `.cache/star-enrichment/` remains the durable checkpoint.

If the run is already complete and you starred new GitHub repositories later, refresh the existing workspace first, then resume:

```bash
just aster-task-refresh <run-id>
just aster-task-resume <run-id>
```

The refresh command runs `enrich:init -- --incremental` inside the run workspace and adds only newly starred repositories to the queue.

## Weekly OSS Observatory refresh

The long enrichment refresh is scheduled on `aster`, not on the local OSS Observatory app machine. This keeps the expensive worker local to `aster`; the local app syncs the completed artifact later.

Dry-run the systemd timer install from `marigold`:

```bash
just aster-github-stars-weekly-install --dry-run
```

Install or update the weekly timer:

```bash
just aster-github-stars-weekly-install
```

Inspect timer and recent logs:

```bash
just aster-github-stars-weekly-status
```

Uninstall if needed:

```bash
just aster-github-stars-weekly-uninstall
```

Default cadence:

```txt
Sun *-*-* 02:00:00 UTC
```

Default run id:

```txt
github-stars-20260526-160627
```

The installed runner uses a lock, skips if the tmux session is already running, refreshes the existing queue incrementally, then resumes the existing run in tmux. Logs live on `aster` at:

```txt
/var/log/oss-observatory/github-stars-weekly.log
```

Do not clean a long run automatically. Use this order:

1. `just aster-task-status <run-id>`
2. `just aster-task-collect <run-id>`
3. `just aster-task-review <run-id>`
4. review `/tmp/aster-runs/<run-id>/`
5. only then `just aster-task-clean <run-id>`

## Task lifecycle model

For long pi tasks launched from `marigold`:

1. Create a unique task workspace on `aster`.
2. Copy only the required task context.
3. Inject durable worker secrets from `/etc/pi-worker/worker.env` and temporary task secrets from `/srv/pi-worker/runs/<run-id>/.env` if required.
4. Run pi to completion.
5. Collect only allowlisted artifacts/logs back to `marigold`.
6. Remove the task workspace and temporary task secrets.

`aster` remains long-lived; task workspaces do not.

Recommended run layout for #223:

```txt
/srv/pi-worker/runs/<run-id>/
  input/
  work/
  artifacts/
  logs/
  .env
```

Collect `artifacts/` and explicit safe summaries only, never the full run directory.

## Clover provider for Pi enrichment

The GitHub stars enrichment worker should use Clover instead of direct/expiring Codex OAuth credentials. Re-apply the runtime provider wiring after Pi runtime syncs or credential changes:

```bash
hosts/aster/scripts/configure-clover-provider.sh
```

This retrieves the runtime-only CLIProxyAPI key from CT `115` (`clover`), stores it on Aster as `/etc/pi-worker/clover-api-key`, discovers the authenticated `/v1/models` catalog, and configures those text-capable models in Pi through `openai-responses`. The exact API identifier for the default is `clover/gpt-6-luna`. The bootstrap migrates the former `clover/gpt-5.3-codex-spark` default to GPT-6 Luna, but preserves any later explicit valid selection. The key is never printed.

`sync-pi-runtime.sh` also adds the worker's `clover/gpt-6-luna` provider to the staged Pi configuration, without changing the shared default model. It references the existing Aster key file; synchronization does not provision that key. Other Clover models configured by the bootstrap must be rediscovered after a runtime sync.

Inspect the current model and sanitized catalog:

```bash
just aster-task-model github-stars-20260526-160627
just aster-task-models github-stars-20260526-160627
```

Choose a model for the next worker start:

```bash
just aster-task-set-model github-stars-20260526-160627 clover/gpt-6-luna
```

Selection fails closed if the worker is running or the model is absent from Clover's current catalog. Both the weekly timer and manual resume load `PI_ENRICH_MODEL` from the same mode-0600 run environment. To roll back, stop the worker and select another model returned by `aster-task-models`; never edit the provider key or expose it to the application/browser.

## Secrets

See `secrets-policy.md`.

`aster` is allowed to be powerful. Broad worker credentials are acceptable when they make automation useful, provided they are stored outside the repo and documented by name, purpose and revocation path.

Real files on `aster`:

```txt
/etc/pi-worker/worker.env
/etc/pi-worker/secrets-manifest.md
/srv/pi-worker/runs/<run-id>/.env
```

Repo examples:

```txt
hosts/aster/services/ai-worker/pi-worker.env.example
hosts/aster/services/ai-worker/secrets-manifest.example.md
```

Before collecting artifacts, future #223 scripts should scan the selected artifact set for obvious tokens/API keys and stop on matches.

## Safety

- Do not run production services here by default.
- Do not commit secrets or collect them as artifacts.
- Do not sync all of `marigold:~/code/agents` on every task launch; sync explicitly at bootstrap/update time.
- Prefer Tailscale/MagicDNS over Avahi/mDNS.

## Avahi/mDNS

Avahi is currently present but not required. If no workflow needs `.local` discovery, remove or disable it in a dedicated cleanup task rather than as part of the pi prerequisite bootstrap.

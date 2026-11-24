# hyacinth

`hyacinth` is the flower name for CT `136` on `crocus` (CT `113` until the infra#901 cutover on 2026-11-19); its legacy name was `hermes-runner`.

## Why it exists

It runs Hermes Agent in gateway mode for remote messaging access, and a separately supervised [Plannotator Inbox](services/plannotator-inbox/README.md).

Google Workspace pro et Beeper sont préparés pour Hermes via le [profil gogcli](services/gogcli/README.md) et un [Beeper Server local](services/beeper-server/README.md). Voir les [preuves et connexions en attente de #899](integrations-899.md).

## Naming note

`iris` is intentionally not used because it is already the name of a Proxmox node / host in the infra.

## Declarative model

`hyacinth` is a first-class LXC host under `hosts/hyacinth/`.

- CTID: `136`
- Current runtime hostname: `hyacinth`
- Legacy runtime hostname: `hermes-runner`
- Provider: `pve-ct-provider`
- Proxmox node: `crocus`
- Lifecycle: `lab`
- Runtime service: `hermes-gateway.service`

Hyacinth is the only Hermes runtime (infra#902); nothing is mirrored from `marigold` anymore:

```txt
/root/c/hermes-agent                         # pinned Hermes release (services/hermes-gateway/upgrade/)
/root/.hermes            # HERMES_HOME (Hermes default) = Git checkout of jeremiealcaraz/hermes-config (#903)
                         #   Git tracks only SOUL.md, README.md and curated skills (allowlist .gitignore);
                         #   config.yaml, .env, auth.json, memories, sessions, databases: Restic only
/root/.local/bin/hermes -> /root/c/hermes-agent/venv/bin/hermes   # no wrapper, default HERMES_HOME
```

Model routing (2026-11-17) is declared in `hosts/hyacinth/services/hermes-gateway/hermes-models.json` and applied **directly to the Hyacinth runtime `config.yaml`** by `just hyacinth-models` (dry-run, then `just hyacinth-models apply <fingerprint>`; then a gateway restart):

| Role | Provider (`providers.*`) | Model |
|---|---|---|
| Main agent | `clover` (Codex, `codex_responses`) | `gpt-6-luna` |
| Fallback 1 | `clover-claude` (Claude, `openai_chat`) | `claude-haiku-5-5` |
| Fallback 2 | `clover` | `gpt-5.6-luna` |
| Auxiliary tasks (vision, compression, …) | `clover-claude`, `fallback_chain` → `clover` | `claude-haiku-5-5` |

Claude is a separate provider key on purpose: Hermes tracks credential cooldowns per provider, so a Codex quota exhaustion must not mark the Claude route unavailable. Both reuse `CLOVER_API_KEY`. The tool only touches `model`, `fallback_providers`, the declared `providers.*` entries and `auxiliary.<declared task>.{provider,model,base_url,fallback_chain}`; it refuses drift and keeps a private backup. Tests: `just hyacinth-models-test`.

All other non-default Hermes settings (behaviour, personality, voice, approvals, toolsets per platform, retention, Matrix off, …) are declared in `hosts/hyacinth/services/hermes-gateway/hermes-settings.yaml` (infra#901) and applied the same way by `just hyacinth-hermes-settings` (dry-run, then `just hyacinth-hermes-settings apply <fingerprint>`; then a gateway restart). Only the declared leaves are managed; anything not declared keeps the Hermes default of the pinned release. The tool refuses keys unknown to Hermes's own `hermes config set` checker unless listed in `outside_hermes_schema` (keys the code reads but the checker does not know), secret-like key names and model keys. `apply.sh` refuses to continue if either declaration drifted. Tests: `just hyacinth-hermes-settings-test`.

Where each piece of Hermes state comes from:

| What | Declared in | Applied by | Lands in |
|---|---|---|---|
| Models, providers, fallbacks, auxiliary routes | `services/hermes-gateway/hermes-models.json` | `just hyacinth-models` | `~/.hermes/config.yaml` |
| Other settings (behaviour, voice, approvals, toolsets, Matrix off, …) | `services/hermes-gateway/hermes-settings.yaml` | `just hyacinth-hermes-settings` | `~/.hermes/config.yaml` |
| Loopback API server | `scripts/configure-hermes-api-server.sh` | `apply.sh` | `~/.hermes/.env` |
| API keys and tokens | 1Password (`services/hermes-gateway/hermes-env-secrets.json`) | `just hyacinth-env-secrets` | `~/.hermes/.env` |
| Personality text, curated skills, `config.yaml`, plugins, hooks, cron scripts and job definitions (#917) | Gitea `hermes-config` | Git checkout + `hermes-config-sync.timer` | `~/.hermes/SOUL.md`, `skills/`, `config.yaml`, `plugins/`, `hooks/`, `scripts/`, `cron-definitions.json` |
| Memory, sessions, auth, databases, cron jobs | runtime only | Restic restore | `~/.hermes/` |
| Hermes release | `services/hermes-gateway/release.json` | `just hyacinth-apply` / `just hyacinth-hermes-release` | `/root/c/hermes-agent` |

Keys present in `config.yaml` but deliberately not declared are leftovers that Hermes 0.21.5 no longer reads (for example `session_reset`, top-level `EMAIL_HOME_ADDRESS` — the address comes from `.env` —, `smart_model_routing`, `model_catalog.ttl_hours`, `memory.flush_min_turns`, `delegation.default_toolsets`, the old `agent.personalities` list). They are harmless and are not recreated on a fresh install.

**Matrix** is off (`platforms.matrix.enabled: false`). To turn it back on: move `MATRIX_ACCESS_TOKEN` (today only in `~/.hermes/.env`, backed up by Restic) into 1Password and add it to `hermes-env-secrets.json` with the non-secret `MATRIX_HOMESERVER`, `MATRIX_ALLOWED_USERS`, `MATRIX_HOME_ROOM`/`MATRIX_HOME_CHANNEL`; set `enabled: true` in `hermes-settings.yaml`; run `just hyacinth-env-secrets`, `just hyacinth-hermes-settings` then `apply <fingerprint>`, and restart `hermes-gateway`.

`.env` secrets have a single source in 1Password and are injected by `just hyacinth-env-secrets` (mapping `services/hermes-gateway/hermes-env-secrets.json`); the loopback API server settings come from `scripts/configure-hermes-api-server.sh`. Skill edits made by Hermes are published to `hermes-config` `main` by `hermes-config-sync.timer` ([services/hermes-config/README.md](services/hermes-config/README.md)). The systemd unit sets `HERMES_HOME=/root/.hermes` and `WorkingDirectory=/root/c/hermes-agent`.

User-owned project checkouts that Hermes should work on belong under:

```txt
/root/c/workspaces
```

This keeps `/root/c` readable as the code area while preserving clear boundaries:

```txt
/root/c/hermes-agent   # deployed Hermes source; infra-owned, not a user workspace
/root/c/workspaces     # user Gitea project checkouts; intended for frequent Hermes/Plannotator work
```

Plannotator annotation roots allow this workspace root, not all of `/root/c`, so project files are convenient to annotate without exposing Hermes runtime secrets or infra checkouts. The wrapper also allows a runtime input staging directory for Telegram inline text or generated markdown:

```txt
/root/.hermes/plannotator-inputs
```

Local annotation targets are resolved through `realpath` before validation, so symlinks inside an allowed root cannot escape to `/etc`, `/root/.ssh`, Hermes runtime secrets, or infra checkouts. HTTP(S) URL targets are still allowed directly. Operators can override the local allowlist with `HERMES_PLANNOTATOR_ALLOWED_ROOTS=/path/one:/path/two` when intentionally debugging.

Workspace Git access uses a separate hyacinth-owned account SSH key:

```txt
/root/.ssh/hyacinth-hermes-workspaces-ed25519
```

The public key is registered as a Gitea account SSH key for broad user-repo access. It is intentionally distinct from the repo-scoped `hermes-config` deploy key. Use the SSH host alias below for workspace clones so Git selects the workspace key:

```txt
host.tailnet.example
```

Example:

```bash
cd /root/c/workspaces
git clone gitea@host.tailnet.example:jeremiealcaraz/my-repo.git
```

## Commands

```bash
cd ~/code/infra

# Create CT136 if absent, check restored state, clone hermes-config, link skills/launcher,
# inject .env secrets from 1Password (run inside the op-work tmux session), install systemd unit
just hyacinth-apply

# Apply and intentionally restart the gateway after reviewing interruption impact
HYACINTH_RESTART=1 just hyacinth-apply

# Check CT, Tailscale, hermes-config, service, process and Plannotator CLI
just hyacinth-check

# Rebuild and install the Plannotator CLI only
just hyacinth-plannotator-install

# Install/update the Hermes-facing Plannotator wrapper only
just hyacinth-plannotator-wrapper-install

# Clone/refresh hermes-config and its deploy key; install the skill publishing timer
just hyacinth-hermes-config-checkout
just hyacinth-hermes-config-sync

# Configure/refresh account-level Gitea SSH access for /root/c/workspaces
just hyacinth-workspaces-git-access

# Preview/check the native Restic backup declaration
just hyacinth-backup-setup-dry-run
just hyacinth-backup-setup check

# Restore latest snapshot privately and verify files/SQLite without replacing live state
just hyacinth-restore-smoke apply
```

## Plannotator CLI

`hyacinth` also carries an infra-managed Plannotator CLI for Telegram-driven annotation sessions. The installer builds the Plannotator checkout on `marigold` as a Linux Bun executable and copies it into the CT:

```txt
/usr/local/bin/plannotator
/usr/local/share/plannotator/build-info
```

The Linux binary comes from the private Gitea release pinned in `services/plannotator-inbox/release.json`. The installer downloads it using the operator's Tea configuration and checks its SHA-256 before installation. The Plannotator factory records the upstream source and personal adaptations in the release manifest.

Reinstall just this binary with:

```bash
cd ~/code/infra
just hyacinth-plannotator-install
```

`just hyacinth-apply` also installs it by default. Set `HYACINTH_INSTALL_PLANNOTATOR=0` to skip this during an apply.

Hermes should call the wrapper, not the raw CLI:

```bash
hermes-plannotator-annotate <file.md | file.txt | file.html | https://... | folder/>
```

The wrapper prints the stable URL to stderr for Telegram sharing:

```txt
https://host.tailnet.example/
```

and emits one JSON object on stdout after the user approves, closes, or submits annotations. It sets `PLANNOTATOR_REMOTE=1`, `PLANNOTATOR_PORT=19432`, and `PLANNOTATOR_SKIP_BROWSER_OPEN=1` internally.

The wrapper enforces the current MVP constraint of one active remote session at a time with a non-blocking `flock` on `${HERMES_PLANNOTATOR_LOCK:-/run/lock/hermes-plannotator.lock}`. A second concurrent invocation exits with JSON like:

```json
{"url":"https://host.tailnet.example/","decision":"error","error":"another Plannotator session is already running"}
```

This makes the one-session-at-a-time contract explicit until the async callback flow has first-class per-session routing.

## Hermes runtime auth/model notes

The systemd unit pins:

```txt
HERMES_HOME=/root/.hermes
```

so the gateway and the manual `hermes` command share the same `/root/.hermes` (Hermes default, #903).
Hermes model traffic goes through Clover (`https://host.tailnet.example/v1`) as declared in `hermes-models.json`; `just hyacinth-apply` refuses to continue if the live routing drifted from it.

Runtime state (all SQLite databases/sidecars, `memories/`, `sessions/`, `cron/`, pairing/platform metadata and review state) is owned by `hyacinth` under `/root/.hermes` and is never copied from marigold. Versioned skills and `SOUL.md` are tracked by the hermes-config Git checkout that is `/root/.hermes` itself; everything else there is ignored by Git.

Live runtime backups are created from the CT, not from marigold's local Hermes checkout. The default Restic repository is:

```txt
rclone:gdrive_crocus:hyacinth-hermes-runtime
```

The previous marigold launchd backup `com.jeremiealcaraz.hermes-restic-backup` targeting `rclone:gdrive_backup:hermes` is retired. It must not be treated as the live Hermes runtime backup anymore.

### Backup boundary for Git-native skills

Restic/rclone backs up **mutable runtime state** only. Git must remain the source of truth for versioned skills and source code.

Backed up by the native `hermes-runtime-restic-backup.service` inside the CT (see [the authoritative backup procedure](services/hermes-gateway/backup/README.md)):

- all SQLite databases, copied through the SQLite backup API inside the CT;
- `memories/`, `sessions/`, `cron/`;
- runtime config/secrets: `.env`, `auth.json`, `config.yaml`, `SOUL.md`;
- gateway/channel/platform metadata such as `channel_directory.json`, `gateway_state.json`, `matrix_threads.json`, `pairing/`, `platforms/` when present.

Intentionally **not** backed up as runtime state:

- `/root/c/hermes-agent` source checkout;
- versioned skill files under `/root/.hermes/skills/` (Git, hermes-config);
- logs, transient backups, caches, virtualenvs, node modules, `.skills_prompt_snapshot.json`, and Restic password material.

This boundary is important for the Git-native skill workflow: if Hermes creates or patches a skill, that change is published to `hermes-config` by `hermes-config-sync.timer`, not by relying on the Restic runtime snapshot. Conversely, restoring a Restic snapshot should recover conversation/auth/runtime state without overwriting Git-managed skills.

The backup includes runtime secrets such as `.env` and `auth.json`; restore may still require re-authentication if provider refresh tokens have expired or been revoked.

## Mise à niveau contrôlée de Hermes

[`services/hermes-gateway/release.json`](services/hermes-gateway/release.json)
épingle le commit du fork publié sur Gitea, la version affichée, Python, uv et
les extras. `just hyacinth-apply` utilise ce fichier à la reconstruction ; il
réutilise une release déjà installée et refuse de changer le lien actif.

**Règle unique pour le code de Hermes :** toute modification du fork se fait dans
la copie de travail `~/code/hermes-agent` sur Marigold (branche `main`), puis est
poussée sur Gitea (`jeremiealcaraz/hermes-agent`), puis installée sur Hyacinth
via ce manifeste. Jamais de clone temporaire (`/tmp/...`) ni de modification sur
Hyacinth : la copie de Marigold reste ainsi identique à ce qui tourne, sans
synchronisation automatique. Avant de commencer, vérifier qu'elle est propre et à
jour (`git status`, `git pull --ff-only`). Le code ne change jamais côté Hyacinth ;
ce que Hermes apprend (skills, mémoire) vit dans `hermes-config` et Restic.

Pour préparer une prochaine version, publier le candidat dans le fork, puis
modifier le manifeste (version et commit ; adapter les pins Python/uv ou les
extras seulement si nécessaire) :

```sh
just hyacinth-hermes-release plan     # local, sans SSH
just hyacinth-hermes-release stage    # installe le candidat sans modifier le lien actif
just hyacinth-hermes-release verify   # vérifie le lien, le stamp et Python du CT
```

Le basculement reste une opération séparée : tester sur une copie restaurée,
vérifier qu'aucune tâche n'est en cours, sauvegarder l'état avant migration,
puis contrôler le redémarrage et conserver le retour arrière. Ne pas utiliser
`HYACINTH_RESTART=1` ou un sync en place pour changer de version. Le dossier
[`upgrade/`](services/hermes-gateway/upgrade/) conserve le dossier historique de
la #842 ; son contrôleur est spécifique à l'ancien saut de version.

## Safety

- Do not rename Proxmox/OS/Tailscale here; #207 owns safe rename flows.
- Do not run `tailscale up --reset`.
- Do not commit Hermes `.env`, `auth.json`, or `config.yaml` values.
- If the unmanaged gateway process is still running, `apply.sh` stops it before starting the systemd-managed service.
- `apply.sh` does not restart an already active `hermes-gateway.service` unless `HYACINTH_RESTART=1` is set.

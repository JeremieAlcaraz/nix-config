# Runbook — hyacinth

## Vue d'ensemble — de quoi est fait Hermes

Hermes = **3 dépôts Git + 1 sauvegarde Restic + 1Password**. Rien d'autre n'est nécessaire pour le reconstruire ; aucune pièce ne vient de Marigold.

| Pièce | Contenu | Où | Qui l'écrit |
|---|---|---|---|
| `infra` (Git) | La recette : scripts, réglages déclarés (`hermes-settings.yaml`, `hermes-models.json`), version épinglée (`services/hermes-gateway/release.json`), cette procédure | Gitea `jeremiealcaraz/infra` (copie de travail : `~/code/infra` sur Marigold) | Jérémie / agents |
| `hermes-agent` (Git) | Le code de Hermes (fork avec Plannotator) ; Hyacinth installe une version figée par commit, sans checkout | Gitea `jeremiealcaraz/hermes-agent` → `/root/c/hermes-agent.releases/<commit>` (copie de travail : `~/code/hermes-agent`, seul endroit où le code se modifie) | Jérémie / agents, à chaque publication |
| `hermes-config` (Git) | `SOUL.md`, les skills versionnés (liste dans `skills/.versioned-skills`), `config.yaml`, `plugins/`, `hooks/`, `scripts/` et `cron-definitions.json` (définitions des tâches, sans leur état ; #917) | Gitea `jeremiealcaraz/hermes-config` = checkout dans `/root/.hermes` | Hermes ; poussé par `hermes-config-sync.timer` toutes les 15 min |
| Restic | L'état vécu : mémoire (`memories/`), sessions, tâches planifiées (`cron/`), bases SQLite, `config.yaml`, `.env`, `auth.json`, tous les skills ; plus Plannotator et Beeper | `rclone:gdrive_crocus:hyacinth-hermes-runtime` (Google Drive) | Timers quotidiens (Hermes 03:10, Beeper 03:35, Plannotator 04:00) |
| 1Password | Secrets : mot de passe Restic, jetons Telegram/Clover/Notion/Gmail…, login Desktop | Coffre `agents` pour Clover, `Personal` pour les autres (`hermes-env-secrets.json`, `backup/README.md`) | Jérémie |

Perte maximale en cas de panne : l'état vécu depuis la dernière sauvegarde Restic (≤ 1 jour) ; les skills sont aussi sur Gitea à 15 min près.

### Restaurer Hermes — ordre

1. Créer un CT vide nommé `hyacinth-rehearsal` (jamais démarré en parallèle de la production pour les services).
2. `restore-runtime.sh` : récupère `/root/.hermes` et Plannotator depuis Restic (mot de passe dans 1Password, session tmux `op-work`).
3. `apply.sh` : installe la version de `hermes-agent` épinglée dans `infra`, rattache `/root/.hermes` à `hermes-config`, remet les secrets depuis 1Password, Desktop, Plannotator.
4. Outils agent (gogcli, Beeper), `ntn-setup.sh`, puis `compare-hosts.sh`.
5. Bascule (identité Tailscale, Beeper, timers), puis `post-cutover-check.sh`.

Détail pas à pas : [Recreating Hyacinth on a fresh CT](#recreating-hyacinth-on-a-fresh-ct-infra901) et [Cutover](#cutover-done-once-2026-11-19-ct-113--ct-136). Contrat de sauvegarde : [backup/README.md](services/hermes-gateway/backup/README.md). Avant de toucher à la production, valider la sauvegarde sans risque : `just hyacinth-restore-smoke apply`. Procédure éprouvée le 2026-11-19 (infra#901, CT 113 → CT 136).

## Upgrade Hermes — arrêt avant production

Pour la #842, suivre le [dossier de mise à niveau contrôlée](services/hermes-gateway/upgrade/README.md).
Les recettes normales ci-dessous ne constituent pas un upgrade atomique : ne pas
les exécuter pour passer de 0.17.0 à 0.21.5 sans validation de la fenêtre et du rollback.
Un `sync --source-only` protège les données/configuration mais extrait encore en
place : ce n'est **pas** une commande sûre de basculement de version.

## Démarrage Proxmox

`spec.lxc.onboot: true` déclare le démarrage automatique. Vérification :
`just guest-onboot hyacinth check`. Convergence autorisée :
`just guest-onboot hyacinth apply hyacinth:136` (aucun redémarrage).

## Inspect

```bash
ssh crocus 'pct exec 136 -- pgrep -af "hermes_cli.main gateway"; pct exec 136 -- tailscale status --self'
just hyacinth-check
```

## Apply declared state

Run from `marigold` in the infra repo:

```bash
just hyacinth-apply
```

The apply flow:

1. ensures CT `136` exists, provisioning via `pve-ct-provider` only if absent;
2. refuses to continue if `HERMES_HOME` (`config.yaml`, `.env`, `auth.json`) is missing: restore it from Restic first ([backup procedure](services/hermes-gateway/backup/README.md)); nothing is copied from `marigold`;
3. attaches `/root/.hermes` to the `hermes-config` Git repo from Gitea with its repo-scoped write deploy key (`just hyacinth-hermes-config-checkout`), checking out only missing tracked files and never overwriting restored state;
4. links `/root/.local/bin/hermes` directly to `/root/c/hermes-agent/venv/bin/hermes` (no wrapper; default `HERMES_HOME`, #903);
5. injects `.env` secrets from 1Password (`hermes-env-secrets.py apply`; run inside the authenticated `op-work` tmux session);
6. sets the loopback API server settings (the key itself comes from 1Password);
7. refuses to continue if model routing drifted from `hermes-models.json` (`just hyacinth-models`) or other settings from `hermes-settings.yaml` (`just hyacinth-hermes-settings`);
8. ensures Plannotator annotation roots exist (`/root/c/workspaces` and `/root/.hermes/plannotator-inputs`);
9. configures account-level Gitea SSH access for `/root/c/workspaces` through a dedicated workspace key;
10. downloads the pinned Plannotator Gitea release, verifies its SHA-256 and installs it to `/usr/local/bin/plannotator` unless `HYACINTH_INSTALL_PLANNOTATOR=0` is set;
    it also installs the pinned Hermes release (exposing the pinned `uv` as `/root/.local/bin/uv`), the managed Node runtime and browser tools, and the pinned `tirith` scanner (`install-tirith.sh`);
10b. installs Plannotator Inbox (`services/plannotator-inbox/apply.sh`) and the Hermes Desktop backend (`install-desktop-backend.sh`: `auth.env` from the 1Password login `hermes-webui`, web UI built from the installed release, unit);
11. installs `hosts/hyacinth/services/hermes-gateway/systemd/hermes-gateway.service`;
12. ensures the Python venv exists and can import Hermes (the Hermes release itself is deployed by the [controlled upgrade](services/hermes-gateway/upgrade/README.md));
13. stops any unmanaged `hermes_cli.main gateway run` process;
14. enables and restarts `hermes-gateway.service` when `HYACINTH_RESTART=1` is set.

### Recreating Hyacinth on a fresh CT (infra#901)

Production is CT 136 since the cutover of 2026-11-19. The previous CT 113 (`hyacinth-retired`) was deleted on 2026-11-22 after isolated restore checks for Hermes, Beeper and Plannotator. Its complete stopped-container backup is retained on Crocus as `local:backup/vzdump-lxc-113-2026_11_22-18_42_06.tar.zst` (archive integrity checked; this local backup is not an off-site copy).

Gitea SSH keys of production keep their rehearsal names: `hyacinth-rehearsal-workspaces` (user key, `/root/.ssh/hyacinth-rehearsal-workspaces-ed25519`) and `hyacinth-rehearsal-hermes-config` (write deploy key on `hermes-config`). Gitea cannot rename keys and rotating them only for the name was not worth it. The CT 113 keys (`hyacinth-hermes-workspaces`, `hyacinth-hermes-config`) were deleted on 2026-11-23 (infra#916). A future rebuild sets `HYACINTH_GITEA_WORKSPACES_KEY_TITLE`/`HYACINTH_HERMES_CONFIG_KEY_TITLE` and the key paths explicitly.

Order on the new CT (`HYACINTH_CTID=<id>`; any CT other than the production CTID must be named `hyacinth-rehearsal` and is never started, nor gets backup timers, before cutover):

1. `hosts/hyacinth/scripts/restore-runtime.sh` — `HERMES_HOME` and `/root/.plannotator` from Restic (Beeper Server state only at cutover, with the old server stopped);
2. `hosts/hyacinth/scripts/apply.sh` with `HYACINTH_START=0` and rehearsal-specific Gitea key titles/paths;
3. agent tools: `just capabilities plan/apply` for `gogcli`, `beeper-cli`, `beeper-server` (`HYACINTH_CTID` set: the plan carries `target_node: hyacinth-rehearsal`), then `HYACINTH_CTID=<id> hosts/hyacinth/services/gogcli/import-pro.sh` in the `op-work` session (shared pro identity, no new consent);
4. `HYACINTH_CTID=<id> hosts/hyacinth/scripts/ntn-setup.sh`;
5. `hosts/hyacinth/scripts/compare-hosts.sh <production> <id>` — read-only structural diff (no values; both CT ids are mandatory and must be `hyacinth*` CTs, since CT ids are reused); remaining differences must each be explained (history, leftovers, live state, cutover-only items).
6. after cutover, `hosts/hyacinth/scripts/post-cutover-check.sh` — read-only health JSON (gateway, platforms, release pin, SQLite integrity, Clover model listing).

#### Cutover (done once, 2026-11-19, CT 113 → CT 136)

Never two hosts running Hermes, Beeper or Plannotator at once: services are **disabled**, not just stopped.

1. Check no Hermes cron job is due (`cron/jobs.json`).
2. Old host: `systemctl disable --now` the backup, config-sync and ntn timers, then `hermes-gateway`, `hermes-desktop-backend`, `plannotator-inbox`, `beeper-server`; run `hermes-config-sync` once (skills pushed), then the three backup services by hand. Note the three snapshot ids; `hyacinth-beeper-backup restore-check` must pass.
3. New CT (gateway still stopped, `hermes-config-sync.timer` stopped): `HYACINTH_RESTORE_REPLACE=1 HYACINTH_RESTORE_SNAPSHOT=<runtime> HYACINTH_RESTORE_PLANNOTATOR_SNAPSHOT=<plannotator> restore-runtime.sh apply <id>` in `op-work`. Rehearsal copies go aside to `/root/.local/state/hermes-pre-cutover-<UTC>`; the Git checkout, `node/` and `bin/` stay.
4. Identity: `just ts-service-drain hermes root@hyacinth apply` and the same for `plannotator`; old host `tailscale set --hostname=hyacinth-retired`, `pct set <old> --onboot 0 --hostname hyacinth-retired`, `pct shutdown`. New CT: `pct set <id> --hostname hyacinth --onboot 1 --tags …`, `/etc/hostname`, `/etc/hosts`, `tailscale set --hostname=hyacinth`. Replace the `hyacinth` line in Marigold's `known_hosts` with the new ED25519 host key read through `pct exec`.
5. Beeper: `python3 hosts/hyacinth/services/beeper-server/setup-backup.py` plan/apply, then `ssh root@hyacinth python3 /usr/local/libexec/hyacinth-beeper-backup restore --snapshot <beeper>` (refuses a started or logged-in server), then `systemctl enable --now beeper-server` and `beeper accounts list`.
6. `systemctl enable --now hermes-gateway hermes-desktop-backend plannotator-inbox`; `just ts-service-add hermes root@hyacinth 9119` and `plannotator … 19432` (the plannotator backend only listens during a review session: `ts-serve-on-host.sh` needs a temporary placeholder listener on 19432); `plannotator inbox link --list` must show the peers online.
7. `setup-backup.sh apply hyacinth` (op-work), `plannotator-inbox/apply.sh`, then enable and start all timers (`hermes-runtime-restic-backup`, `beeper-server-backup`, `plannotator-inbox-backup`, `hermes-config-sync`, `ntn-update`) and run each backup once.
8. Copy uncommitted user workspaces (`/root/c/workspaces`) from the stopped old rootfs (`/rpool/data/subvol-<old>-disk-0`).

Skill edits made by Hermes are published to `hermes-config` `main` by `hermes-config-sync.timer` ([services/hermes-config/README.md](services/hermes-config/README.md)); skills created on Hyacinth (not bundled, not from the hub) are allowlisted and versioned automatically (#904).

Configure or refresh account-level Gitea SSH access for user project workspaces:

```bash
just hyacinth-workspaces-git-access
```

This creates `/root/.ssh/hyacinth-hermes-workspaces-ed25519` on the CT if absent, registers its public key as a Gitea account SSH key, and writes an SSH host alias:

```txt
host.tailnet.example
```

Use that alias when cloning user repos under `/root/c/workspaces`, for example:

```bash
cd /root/c/workspaces
git clone gitea@host.tailnet.example:jeremiealcaraz/my-repo.git
```

The workspace key is broad user-repo access by design. Revoke it from Gitea user SSH keys and remove `/root/.ssh/hyacinth-hermes-workspaces-ed25519*` from the CT if the runner should no longer access user project repos.

## Current Git-native skills layout

| Path | Current role | Git status on CT | Notes |
| --- | --- | --- | --- |
| `/root/.hermes` | Hermes runtime (`HERMES_HOME`, Hermes default) and only working copy of `jeremiealcaraz/hermes-config` (#903) | Git checkout, allowlist `.gitignore` | Git tracks `SOUL.md`, `README.md`, curated skills, `config.yaml` (no secret values), `plugins/`, `hooks/`, `scripts/` and `cron-definitions.json` (#917); `.env`, `auth.json`, `cron/jobs.json`, databases, sessions, memories, logs and caches are ignored and backed up by Restic. |
| `/root/.hermes/skills` | Effective skill load path | Real directory | Curated skills tracked by Git; skills installed or bundled by Hermes stay ignored. |
| `/root/c/hermes-agent` | Pinned Hermes release used as service working directory | Not a Git checkout | Symlink to a release deployed by the controlled upgrade. |
| `/root/c/workspaces` | User-owned project workspace root | Git repos cloned on demand | Intended location for books/docs/code projects Hermes works on; Plannotator allows this root instead of all `/root/c`. |
| `/root/.hermes/plannotator-inputs` | Plannotator input staging root | Runtime state | Temporary/generated markdown inputs for Telegram or agent-prepared annotation sessions. |

Effective service settings:

```txt
WorkingDirectory=/root/c/hermes-agent
HERMES_HOME=/root/.hermes
ExecStart=/root/c/hermes-agent/venv/bin/python -m hermes_cli.main gateway run --replace
EnvironmentFile=-/root/.hermes/.env
```

Skills and state protection:

- `configure-hermes-config-checkout.sh` never overwrites an existing checkout or deletes keys; it refuses an unexpected `origin`.
- `hermes-config-sync.timer` only commits `skills/`, `plugins/`, `hooks/`, `scripts/`, `config.yaml` and `cron-definitions.json` after a secret guard (#917), fast-forwards, and never rebases, merges, resets or force-pushes; it stops on divergence or other local changes.
- The `hermes-config` deploy key is stored only on `hyacinth`; credential material is never committed.

## Plannotator CLI

Async callback design for the next Telegram/Plannotator iteration is documented in [`plannotator-async-callback-design.md`](services/hermes-gateway/plannotator-async-callback-design.md). The current wrapper remains synchronous until `infra#384` and `infra#385` implement that contract.

Rebuild and install only the Plannotator binary:

```bash
just hyacinth-plannotator-install
```

Install or update only the Hermes-facing wrapper:

```bash
just hyacinth-plannotator-wrapper-install
```

The installer cross-compiles the Plannotator hook server with Bun for Linux x64, copies it into CT136, and writes build metadata to:

```txt
/usr/local/share/plannotator/build-info
```

Smoke-test the installed CLI and wrapper:

```bash
ssh crocus 'pct exec 136 -- plannotator --help'
ssh crocus 'pct exec 136 -- plannotator annotate --help'
ssh crocus 'pct exec 136 -- hermes-plannotator-annotate --help'
```

For a non-interactive startup smoke test, use a short timeout because Plannotator waits for browser feedback:

```bash
ssh crocus 'pct exec 136 -- sh -lc '\''
  echo "# Plannotator smoke" > /tmp/plannotator-smoke.md
  PLANNOTATOR_REMOTE=1 PLANNOTATOR_PORT=19432 PLANNOTATOR_SKIP_BROWSER_OPEN=1 \
    timeout 5s plannotator annotate --json --gate /tmp/plannotator-smoke.md || true
'\'''
```

For the Hermes wrapper, run it from the CT and open the reported URL from any Tailscale-connected browser:

```bash
ssh root@hyacinth 'sh -lc '\''
  mkdir -p /tmp/hermes-plannotator
  echo "# Wrapper smoke" > /tmp/hermes-plannotator/wrapper-smoke.md
  HERMES_PLANNOTATOR_ALLOWED_ROOTS=/tmp/hermes-plannotator hermes-plannotator-annotate --sync /tmp/hermes-plannotator/wrapper-smoke.md
'\'''
```

The stable URL to share is:

```txt
https://host.tailnet.example/
```

The wrapper defaults to async callback mode. Routing comes from an explicit callback chat, otherwise the current Telegram session chat/topic, then the legacy home channel. Missing routing refuses startup rather than opening a session without a callback. Callback registration uses `/root/c/hermes-agent/venv/bin/python`; system Python does not contain the Hermes package. Use `--sync` only for deliberate CLI debugging, which has no Telegram callback.

The wrapper keeps stdout reserved for a single JSON object (immediate `pending` in async mode, final decision in `--sync` mode) and prints progress/URL information to stderr. It passes this URL as `PLANNOTATOR_PUBLIC_URL` in both sync and async modes. In remote mode, upstream uses that origin's hostname for its Host allowlist; a loopback-only HTTP test will miss a missing proxy hostname.

The Tailscale Service needs both its proxy configuration and a host advertisement. Inspect the service configuration with `tailscale serve status --json` (plain `status` can say `No serve config` while a named Service exists). If the existing `svc:plannotator` configuration points to `http://127.0.0.1:19432` but Hyacinth is no longer advertising it, restore the advertisement:

```bash
ssh crocus 'pct exec 136 -- tailscale serve advertise svc:plannotator'
```

Verify the full HTTPS URL from another tailnet device, including the JavaScript assets. A timeout before TCP connects points to routing or service advertisement; HTTP 403 with `X-Plannotator-Error: host_not_allowed` points to the session's proxy hostname configuration. Changes to `PLANNOTATOR_PUBLIC_URL` require a fresh Plannotator process.

The wrapper origin contract can be checked locally without networking or real callback data:

```bash
python3 -m unittest discover -s hosts/hyacinth/tests -p 'test_plannotator_wrapper.py'
```

### Annotation root restrictions

The wrapper accepts HTTP(S) URLs directly. Local files and folders must resolve through `realpath` under one of these default roots:

```txt
/root/c/workspaces
/root/.hermes/plannotator-inputs
```

If a local target is outside those roots, the wrapper refuses before starting Plannotator and emits JSON on stdout:

```json
{"url":"https://host.tailnet.example/","decision":"error","error":"target is outside allowed Plannotator annotation roots"}
```

This protects Hermes runtime secrets, SSH keys, `/etc`, and `/root/c/hermes-agent` from accidental annotation exposure. Symlinks are resolved before the allowlist check, so a link inside `/root/c/workspaces` that points outside the allowed roots is refused.

Override only for deliberate operator debugging:

```bash
HERMES_PLANNOTATOR_ALLOWED_ROOTS=/path/one:/path/two hermes-plannotator-annotate /path/one/file.md
```

### Remote session locking

The wrapper enforces the MVP invariant of one active Plannotator remote session at a time using a non-blocking `flock` on:

```txt
${HERMES_PLANNOTATOR_LOCK:-/run/lock/hermes-plannotator.lock}
```

If another annotation session is already active, a concurrent invocation refuses immediately and emits a JSON error on stdout:

```json
{"url":"https://host.tailnet.example/","decision":"error","error":"another Plannotator session is already running"}
```

It also prints a human-readable refusal line to stderr with the lock path. This is intentional: until callback URLs carry per-session routing, waiting in a queue would make Telegram UX ambiguous and risk stale feedback.

## Check

```bash
just hyacinth-check
```

Expected:

- CT `136` is running;
- Tailscale self identity responds;
- `/root/.hermes/{config.yaml,auth.json,.env}` exist on the CT;
- `/root/c/hermes-agent/pyproject.toml` and `/root/c/hermes-agent/venv/bin/python` exist on the CT;
- `CLOVER_API_KEY` is present in the CT `.env` and can call `https://host.tailnet.example/v1/models`;
- `hermes-gateway.service` is enabled and active;
- exactly one `hermes_cli.main gateway run --replace` process is present;
- `/usr/local/bin/plannotator` is available and supports `plannotator annotate`;
- `/usr/local/bin/hermes-plannotator-annotate` is available and reports the Tailscale URL;
- journald logs are readable.

## STT (voix) — #847, déclaré depuis #901

La transcription des vocaux est déclarée dans
`services/hermes-gateway/hermes-settings.yaml` (bloc `stt`) : provider `openai`,
modèle `whisper-1`, langue `fr`, endpoint `https://api.openai.com/v1` et la
consigne Notion. Elle s'applique comme les autres réglages
(`just hyacinth-hermes-settings`, puis `apply <empreinte>`). Les anciens scripts
`configure-stt-language` et `configure-stt-openai` (#847) sont retirés : ils
faisaient double emploi et portaient une consigne périmée.

La clé `VOICE_TOOLS_OPENAI_KEY` vient de `op://Personal/openai-all-api-key/credential`
et arrive dans le `.env` par `just hyacinth-env-secrets`. Aucun redémarrage requis
sur 0.21.5 : la configuration et la clé audio sont relues à chaque transcription.
Valider par un vrai vocal Telegram.

## Back up live runtime state

See [`services/hermes-gateway/backup/README.md`](services/hermes-gateway/backup/README.md) for the full contract. Backup runs **natively on CT136**, on the same host as the live gateway, matching every other certified workload (Freesia, Fuchsia, Gardenia, Carnation, ...).

```bash
just hyacinth-backup-setup-dry-run
just hyacinth-backup-setup apply
just hyacinth-restore-smoke-dry-run
just hyacinth-restore-smoke apply
```

Repository:

```txt
rclone:gdrive_crocus:hyacinth-hermes-runtime
```

Backed up runtime state, each SQLite database copied through the SQLite online backup API for a consistent point-in-time copy:

- `state.db`, `kanban.db`, `verification_evidence.db`, `response_store.db`;
- `config.yaml`, `SOUL.md`, `.env`, `auth.json`, `channel_directory.json`, `gateway_state.json`, `matrix_threads.json`, `skill-review-branches.json`, `plannotator-confirmations.json`;
- `cron/`, `memories/`, `pairing/`, `platforms/`, `sessions/`, `plannotator-sessions/`.

Not backed up by this Restic job:

- Hermes source code under `/root/c/hermes-agent` (reinstalled from the pinned release);
- logs, caches, lock/PID files and SQLite WAL/SHM sidecar files.

This split is intentional. Runtime snapshots restore mutable Hermes state; Git restores versioned source/skills. The backup intentionally includes secrets. On restore, tokens in `auth.json` may be expired if the snapshot is old; run `hermes status` and re-authenticate providers as needed.

Restore guidance for Git-native skill work:

1. Validate the latest mutable runtime snapshot with `just hyacinth-restore-smoke apply` before any real restore. This command restores into a temporary directory only; it does not recover the live runtime in place.
2. For an actual recovery, follow the dedicated production restore procedure in `services/hermes-gateway/backup/README.md`.
3. Skills are in both places since infra#901: Restic restores all of `skills/` (including agent-created skills and curator state); `hermes-config` on Gitea holds the versioned ones, at most 15 minutes old, and the checkout only adds missing tracked files.
4. If a skill edit is newer than the last Restic snapshot, take it from `hermes-config` history on Gitea.

Retired Marigold-pull mechanism (superseded under #673):

- `hosts/hyacinth/scripts/backup-state.sh` and `hosts/hyacinth/scripts/check-backup.sh` are removed;
- that mechanism pulled runtime state from the CT and ran `restic backup` from Marigold, using Marigold-local credentials; it silently stopped producing snapshots after the companion macOS LaunchAgent was disabled on 2026-05-28;
- `com.jeremiealcaraz.hermes-restic-backup` remains retired and unloaded from launchd; do not re-enable it.

## Logs

```bash
ssh crocus 'pct exec 136 -- journalctl -u hermes-gateway -n 100 --no-pager'
```

Follow logs:

```bash
ssh crocus 'pct exec 136 -- journalctl -u hermes-gateway -f'
```

## Restart

```bash
ssh crocus 'pct exec 136 -- systemctl restart hermes-gateway.service'
```

## Safety

- Do not rename to `iris`; that name is reserved by an existing Proxmox node / host.
- Do not perform Tailscale reset/re-auth in this task.
- Keep real Hermes secrets out of Git; 1Password is their single source, injected with `just hyacinth-env-secrets`.

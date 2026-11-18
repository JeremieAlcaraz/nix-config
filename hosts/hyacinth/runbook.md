# Runbook — hyacinth

## Upgrade Hermes — arrêt avant production

Pour la #842, suivre le [dossier de mise à niveau contrôlée](services/hermes-gateway/upgrade/README.md).
Les recettes normales ci-dessous ne constituent pas un upgrade atomique : ne pas
les exécuter pour passer de 0.17.0 à 0.21.5 sans validation de la fenêtre et du rollback.
Un `sync --source-only` protège les données/configuration mais extrait encore en
place : ce n'est **pas** une commande sûre de basculement de version.

## Démarrage Proxmox

`spec.lxc.onboot: true` déclare le démarrage automatique. Vérification :
`just guest-onboot hyacinth check`. Convergence autorisée :
`just guest-onboot hyacinth apply hyacinth:113` (aucun redémarrage).

## Inspect

```bash
ssh crocus 'pct exec 113 -- pgrep -af "hermes_cli.main gateway"; pct exec 113 -- tailscale status --self'
just hyacinth-check
```

## Apply declared state

Run from `marigold` in the infra repo:

```bash
just hyacinth-apply
```

The apply flow:

1. ensures CT `113` exists, provisioning via `pve-ct-provider` only if absent;
2. refuses to continue if `HERMES_HOME` (`config.yaml`, `.env`, `auth.json`) is missing: restore it from Restic first ([backup procedure](services/hermes-gateway/backup/README.md)); nothing is copied from `marigold`;
3. clones or fetches `/root/c/hermes-config` from Gitea with its repo-scoped write deploy key (`just hyacinth-hermes-config-checkout`);
4. links `/root/.local/state/hermes-runtime/skills` to `/root/c/hermes-config/skills` and `/root/.local/bin/hermes` to its launcher;
5. injects `.env` secrets from 1Password (`hermes-env-secrets.py apply`; run inside the authenticated `op-work` tmux session);
6. sets the loopback API server settings (the key itself comes from 1Password);
7. refuses to continue if model routing drifted from `hermes-models.json` (`just hyacinth-models`);
8. ensures Plannotator annotation roots exist (`/root/c/workspaces` and `/root/.local/state/hermes-runtime/plannotator-inputs`);
9. configures account-level Gitea SSH access for `/root/c/workspaces` through a dedicated workspace key;
10. builds and installs the Plannotator CLI from `~/code/plannotator` to `/usr/local/bin/plannotator` unless `HYACINTH_INSTALL_PLANNOTATOR=0` is set;
11. installs `hosts/hyacinth/services/hermes-gateway/systemd/hermes-gateway.service`;
12. ensures the Python venv exists and can import Hermes (the Hermes release itself is deployed by the [controlled upgrade](services/hermes-gateway/upgrade/README.md));
13. stops any unmanaged `hermes_cli.main gateway run` process;
14. enables and restarts `hermes-gateway.service` when `HYACINTH_RESTART=1` is set.

Skill edits made by Hermes are published to `hermes-config` `main` by `hermes-config-sync.timer` ([services/hermes-config/README.md](services/hermes-config/README.md)).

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
| `/root/c/hermes-config` | Git checkout of `jeremiealcaraz/hermes-config` | Git-managed | Versioned skills, `stt-vocabulary` plugin, vocabulary compiler, launcher. Only working copy. |
| `/root/.local/state/hermes-runtime` | Effective Hermes runtime (`HERMES_HOME`) | Not a Git checkout | Contains config/secrets, runtime DB/state, sessions, memories, logs/caches. |
| `/root/.local/state/hermes-runtime/skills` | Effective skill load path | Symlink to Git checkout | Points to `/root/c/hermes-config/skills`. |
| `/root/c/hermes-agent` | Pinned Hermes release used as service working directory | Not a Git checkout | Symlink to a release deployed by the controlled upgrade. |
| `/root/c/workspaces` | User-owned project workspace root | Git repos cloned on demand | Intended location for books/docs/code projects Hermes works on; Plannotator allows this root instead of all `/root/c`. |
| `/root/.local/state/hermes-runtime/plannotator-inputs` | Plannotator input staging root | Runtime state | Temporary/generated markdown inputs for Telegram or agent-prepared annotation sessions. |

Effective service settings:

```txt
WorkingDirectory=/root/c/hermes-agent
HERMES_HOME=/root/.local/state/hermes-runtime
ExecStart=/root/c/hermes-agent/venv/bin/python -m hermes_cli.main gateway run --replace
EnvironmentFile=-/root/.local/state/hermes-runtime/.env
```

Skills and state protection:

- Maintenance conversationnelle STT (#851) : [scope, livraison ciblée, consentement et limites de recovery](services/hermes-gateway/STT-VOCABULARY-MAINTENANCE.md). Le skill utilise #849 sans activer le plugin ; pas de sync globale pour le livrer.
- `configure-hermes-config-checkout.sh` never overwrites an existing checkout or deletes keys; it refuses an unexpected `origin`.
- `hermes-config-sync.timer` only commits `skills/`, fast-forwards, and never rebases, merges, resets or force-pushes; it stops on divergence or other local changes.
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

The installer cross-compiles the Plannotator hook server with Bun for Linux x64, copies it into CT113, and writes build metadata to:

```txt
/usr/local/share/plannotator/build-info
```

Smoke-test the installed CLI and wrapper:

```bash
ssh crocus 'pct exec 113 -- plannotator --help'
ssh crocus 'pct exec 113 -- plannotator annotate --help'
ssh crocus 'pct exec 113 -- hermes-plannotator-annotate --help'
```

For a non-interactive startup smoke test, use a short timeout because Plannotator waits for browser feedback:

```bash
ssh crocus 'pct exec 113 -- sh -lc '\''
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
ssh crocus 'pct exec 113 -- tailscale serve advertise svc:plannotator'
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
/root/.local/state/hermes-runtime/plannotator-inputs
```

If a local target is outside those roots, the wrapper refuses before starting Plannotator and emits JSON on stdout:

```json
{"url":"https://host.tailnet.example/","decision":"error","error":"target is outside allowed Plannotator annotation roots"}
```

This protects Hermes runtime secrets, SSH keys, `/etc`, `/root/c/hermes-agent`, and `/root/c/hermes-config` from accidental annotation exposure. Symlinks are resolved before the allowlist check, so a link inside `/root/c/workspaces` that points outside the allowed roots is refused.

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

- CT `113` is running;
- Tailscale self identity responds;
- `/root/.local/state/hermes-runtime/{config.yaml,auth.json,.env}` exist on the CT;
- `/root/c/hermes-agent/pyproject.toml` and `/root/c/hermes-agent/venv/bin/python` exist on the CT;
- `CLOVER_API_KEY` is present in the CT `.env` and can call `https://host.tailnet.example/v1/models`;
- `hermes-gateway.service` is enabled and active;
- exactly one `hermes_cli.main gateway run --replace` process is present;
- `/usr/local/bin/plannotator` is available and supports `plannotator annotate`;
- `/usr/local/bin/hermes-plannotator-annotate` is available and reports the Tailscale URL;
- journald logs are readable.

## STT français — correction #847

Depuis Hermes 0.21.5, le default global `stt.language: en` est fusionné avec
le YAML live. `stt.local.language: ''` ne garantit donc plus l'autodétection :
le provider local hérite du global. Fixer explicitement **les deux** à `fr`.
Le modèle reste `base` ; ni Groq ni Turbo ne sont activés. Sans option,
le helper ne modifie pas le lexique. Après accord, ajouter `--add-notion`
aux commandes ci-dessous ajoute **Notion** à `stt.local.initial_prompt` sans
remplacer les termes existants. Un prompt STT global non vide entraîne un refus
car il prendrait le dessus sur le lexique local.

```bash
bash hosts/hyacinth/scripts/configure-stt-language.sh dry-run
# Après approbation explicite de la modification live :
bash hosts/hyacinth/scripts/configure-stt-language.sh apply
```

Le helper préserve les autres valeurs/commentaires, refuse les YAML ambigus et
les modèles/providers non revus, garde une copie privée
`config.yaml.before-stt-847-<id>` et écrit atomiquement. Le dry-run lit le CT
mais ne modifie rien. Ne jamais afficher la config complète : elle peut contenir des secrets.

Aucun redémarrage requis sur cette version : le STT appelle `load_config()` à
chaque transcription ; son cache est invalidé quand le fichier change. Valider
ensuite un vrai vocal Telegram et vérifier `base, lang=fr` dans les logs.
Ne pas clôturer #847 sur le seul test offline. Rejouer le dry-run après restore
ou sync approuvé pour détecter une ancienne config qui réintroduirait le défaut.

Rollback : après revue et approbation, restaurer la copie exacte en écriture
atomique privée (sans afficher son contenu). Attention : cette copie ramène
le défaut anglais et peut écraser des modifications ultérieures ; ne jamais
la restaurer aveuglément. L'autodétection exige `stt.language: ''` **et**
`stt.local.language: ''` explicites, sans override env/plugin.

## STT OpenAI — choix utilisateur #847

Après comparaison du même vocal, OpenAI `whisper-1` reconnaît Notion, Tasks
et Sony alors que `base` local ne reconnaît pas Notion même avec le même contexte.
L'utilisateur approuve l'envoi des vocaux à OpenAI et la facturation API.

Configuration active : provider `openai`, modèle `whisper-1`, langues global/provider
`fr`, endpoint exact `https://api.openai.com/v1`, prompt
« Notion. Créer une tâche dans la base de données Tasks de Notion. ».
Cela ne modifie ni Clover ni le modèle de conversation. Pas de fallback automatique.

Source de vérité de la clé : `op://Personal/openai-all-api-key/credential`,
compte `my.1password.eu`. Copie runtime : `VOICE_TOOLS_OPENAI_KEY` dans le
`.env` live, mode `0600`, couverte par le backup runtime existant. Ne jamais
mettre la clé dans Git, argv, logs ou le chat ; aucune dépendance au presse-papiers
pour une reconstruction.

```bash
bash hosts/hyacinth/scripts/configure-stt-openai.sh dry-run
# Après accord explicite, dans la session tmux dédiée authentifiée auprès de 1Password :
bash hosts/hyacinth/scripts/configure-stt-openai.sh apply
```

Le helper refuse un endpoint inattendu, des credentials explicites dans le YAML,
un provider non revu ou une clé audio existante différente. Il préserve les valeurs
hors STT et les réglages locaux, avec backups privés `.before-openai-stt-847-*`.
Le bloc STT est sérialisé à nouveau ; ses commentaires ne sont pas conservés.
La clé audio est installée avant le changement de provider. Aucun restart requis
sur 0.21.5 : la configuration et la clé audio sont résolues par appel.

Pour revenir au local après approbation : restaurer/revoir **uniquement** la config
pré-OpenAI exacte (provider local, langues fr et lexique), en préservant les changements
ultérieurs. Ne pas restaurer la copie pré-correction de langue qui réintroduit l'anglais.
La clé peut rester dans 1Password ; retrait de sa copie runtime séparé et explicite.

Validation : transcription API via les outils Hermes sans gateway de test,
puis nouveau vocal Telegram réel. Ne pas confondre ces deux niveaux de preuve.

## Vocabulaire STT par profil — #849/#850

Composant offline #849 versionné dans agents ; plugin #850 et contrôles de
installation/activation/rollback décrits dans
[`STT-VOCABULARY-DEPLOYMENT.md`](services/hermes-gateway/STT-VOCABULARY-DEPLOYMENT.md).

```bash
just hyacinth-stt-vocabulary-check
```

Ce check est readonly : baseline OpenAI whisper-1/fr, empreintes du core 0.21.5,
état déclaré du plugin et présence du maître. Aucun import gateway, lecture auth,
appel STT, restart, mise à jour du checkout agents ou activation implicite.
L'installation du bundle, l'init du maître, l'enable et les tests vocaux payants
restent des actions approuvées séparément. Un restart éventuel nécessite accord et
vérification des tâches Telegram actives. Ne pas considérer #850 complète avant
validation vocale/Telegram réelle ; recovery durable du dictionnaire reste #846.

## Back up live runtime state

See [`services/hermes-gateway/backup/README.md`](services/hermes-gateway/backup/README.md) for the full contract. Backup runs **natively on CT113**, on the same host as the live gateway, matching every other certified workload (Freesia, Fuchsia, Gardenia, Carnation, ...).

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

- Hermes source code under `/root/c/hermes-agent`;
- versioned skill files under `/root/c/hermes-config/skills/` (Git);
- logs, caches, lock/PID files and SQLite WAL/SHM sidecar files.

This split is intentional. Runtime snapshots restore mutable Hermes state; Git restores versioned source/skills. The backup intentionally includes secrets. On restore, tokens in `auth.json` may be expired if the snapshot is old; run `hermes status` and re-authenticate providers as needed.

Restore guidance for Git-native skill work:

1. Validate the latest mutable runtime snapshot with `just hyacinth-restore-smoke apply` before any real restore. This command restores into a temporary directory only; it does not recover the live runtime in place.
2. For an actual recovery, follow the dedicated production restore procedure in `services/hermes-gateway/backup/README.md`.
3. Restore/version skills separately from Git (`jeremiealcaraz/agents`), not from Restic.
4. If Hermes patched a skill before a disaster and it was not committed/pushed, expect that skill patch to be absent from Restic; recover it from Git history/branches/PRs, not from the runtime snapshot.

Retired Marigold-pull mechanism (superseded under #673):

- `hosts/hyacinth/scripts/backup-state.sh` and `hosts/hyacinth/scripts/check-backup.sh` are removed;
- that mechanism pulled runtime state from the CT and ran `restic backup` from Marigold, using Marigold-local credentials; it silently stopped producing snapshots after the companion macOS LaunchAgent was disabled on 2026-05-28;
- `com.jeremiealcaraz.hermes-restic-backup` remains retired and unloaded from launchd; do not re-enable it.

## Logs

```bash
ssh crocus 'pct exec 113 -- journalctl -u hermes-gateway -n 100 --no-pager'
```

Follow logs:

```bash
ssh crocus 'pct exec 113 -- journalctl -u hermes-gateway -f'
```

## Restart

```bash
ssh crocus 'pct exec 113 -- systemctl restart hermes-gateway.service'
```

## Safety

- Do not rename to `iris`; that name is reserved by an existing Proxmox node / host.
- Do not perform Tailscale reset/re-auth in this task.
- Keep real Hermes secrets out of Git; 1Password is their single source, injected with `just hyacinth-env-secrets`.

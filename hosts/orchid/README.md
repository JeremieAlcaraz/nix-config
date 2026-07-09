# Orchid — Android phone infra host

Orchid is the Nothing Phone 3a used as a non-NixOS infra host over Tailscale.

Current role:

- expose patched `adb-auto-enable` over Tailscale as the durable UI automation/recovery channel;
- receive clipboard text through Termux:API (`termux-clipboard-set`);
- expose a Termux SSH endpoint over Tailscale when Android keeps Termux alive;
- provide a `tmux` session for manual/agent operations.

This host is intentionally **not** a `nixosConfiguration`. The source of truth is this folder plus the Android/Termux state installed on the phone.

## Facts

See [`facts.json`](./facts.json).

Current values:

- canonical infra name: `orchid`
- current Tailscale device name: `orchid`
- Tailscale MagicDNS name: `orchid`
- Tailscale IP fallback: `192.0.2.20`
- Termux user: `u0_a435`
- SSH port: `8022`
- tmux session: `phone`
- patched ADB endpoint: `orchid:5555` with `192.0.2.20:5555` fallback
- adb-auto-enable Web API: `http://orchid:9093` with `http://192.0.2.20:9093` fallback

## Local secret material

Do not commit SSH private keys.

Default local key path used by scripts:

```bash
~/.ssh/orchid_termux_ed25519
```

If migrating from the prototype, copy the existing key once:

```bash
cp ~/Downloads/tailscale-android-clipboard/keys/termux_nothing_ed25519 ~/.ssh/orchid_termux_ed25519
cp ~/Downloads/tailscale-android-clipboard/keys/termux_nothing_ed25519.pub ~/.ssh/orchid_termux_ed25519.pub
chmod 600 ~/.ssh/orchid_termux_ed25519
```

Override when needed:

```bash
ORCHID_SSH_KEY=/path/to/key hosts/orchid/scripts/check.sh
```

## Daily commands

From the infra repo root, prefer the `just` recipes:

```bash
just orchid-check
just orchid-runtime-check
just orchid-setup-wizard
just orchid-ui-session-on
just orchid-ui-session-status
just orchid-ui-session-off
just orchid-smoke
just orchid-smoke --simulate-termux-failure
just orchid-clipboard "Hello"
just orchid-shell whoami
just orchid-shell tmux ls
just orchid-tmux
just orchid-secrets-render
just orchid-unlock
just orchid-termux-recover status
just orchid-termux-recover
just orchid-adb-build
just orchid-adb-install
just orchid-adb-status
just orchid-adb-switch
just orchid-adb-smoke
```

The underlying scripts remain directly runnable:

```bash
hosts/orchid/scripts/check.sh
hosts/orchid/scripts/smoke.sh
hosts/orchid/scripts/setup-wizard.sh
hosts/orchid/scripts/send-clipboard.sh "Hello"
hosts/orchid/scripts/shell.sh whoami
hosts/orchid/scripts/phone-tmux.sh
```

## Android / Termux requirements

Installed on the phone:

- Termux
- Termux:API
- Termux:Boot
- Tailscale

Installed in Termux:

- `openssh`
- `termux-api`
- `tmux`

Boot script on the phone:

```text
~/.termux/boot/start-sshd
```

Versioned source:

```text
termux/boot/start-sshd
```

The boot script starts `sshd`, recreates the `phone` tmux session, and logs to:

```text
~/.termux/boot/start-sshd.log
```

## Bootstrap shape

For first-time or repair bootstrap, use the guided wizard:

```bash
just orchid-setup-wizard
```

The wizard is safe to rerun. It verifies ADB/device identity, checks Android app packages, prepares the local SSH key, refreshes Termux over SSH when reachable, writes a manual Termux bootstrap script when SSH is not ready yet, applies ADB-visible battery/runtime exemptions, and points to the next validations.

Useful modes:

```bash
just orchid-setup-wizard --usb-only              # first bootstrap: refuse network ADB
just orchid-setup-wizard --skip-termux-refresh   # diagnosis only, no Termux pkg/key refresh
just orchid-setup-wizard --require-apps          # fail if required Android apps are missing
just orchid-setup-wizard-test                    # offline guardrail tests with fake adb
```

ADB UI automation is managed through a patched `adb-auto-enable` fork:

- Gitea app repo: `jeremiealcaraz/adb-auto-enable-orchid`
- versioned patch: [`patches/adb-auto-enable-orchid-localhost.patch`](./patches/adb-auto-enable-orchid-localhost.patch)
- runbook: [`docs/adb-auto-enable-runbook.md`](./docs/adb-auto-enable-runbook.md)
- evaluation log: [`docs/adb-auto-enable-evaluation.md`](./docs/adb-auto-enable-evaluation.md)
- Termux long-idle recovery: [`docs/termux-long-idle.md`](./docs/termux-long-idle.md)
- Android runtime / battery / Tailscale runbook: [`docs/android-runtime-runbook.md`](./docs/android-runtime-runbook.md)
- End-to-end smoke test: [`docs/smoke-test.md`](./docs/smoke-test.md)

Manual Termux bootstrap expects a public key in `ORCHID_SSH_PUBLIC_KEY`:

```sh
ORCHID_SSH_PUBLIC_KEY='ssh-ed25519 ...' sh bootstrap.sh
```

## Diagnostics

Tailscale offline:

```bash
tailscale status | grep -E 'orchid|192.0.2.20'
tailscale ping orchid || tailscale ping 192.0.2.20
```

Runtime/battery/Tailscale diagnostics, SSH port closed/refused, or full host validation:

```bash
just orchid-runtime-check
hosts/orchid/scripts/check.sh
hosts/orchid/scripts/smoke.sh
hosts/orchid/scripts/smoke.sh --simulate-termux-failure
```

The runtime check records Android-observable battery/VPN state. The check script uses Python sockets instead of `nc` so it works from both macOS and Linux. The smoke script validates the declared Orchid stack end-to-end: sops PIN render, Tailscale, ADB, unlock, screenshot, Termux recovery, SSH/tmux, and clipboard.

Temporary UI session for agent-driven app navigation:

```bash
just orchid-ui-session-on
# do UI work
just orchid-ui-session-off
```

Termux long-idle recovery:

```bash
just orchid-secrets-render
just orchid-unlock
just orchid-termux-recover status
just orchid-termux-recover
just orchid-termux-recover-ui
```

Patched `adb-auto-enable` helpers:

```bash
just orchid-adb-build
just orchid-adb-install
just orchid-adb-status
just orchid-adb-switch
just orchid-adb-smoke
```

Legacy/upstream trial helper remains available for rollback and comparison:

```bash
hosts/orchid/scripts/adb-auto-enable-trial.sh help
```

Boot log:

```bash
ssh -i ~/.ssh/orchid_termux_ed25519 -p 8022 u0_a435@orchid 'cat ~/.termux/boot/start-sshd.log'
# fallback if MagicDNS is unavailable:
ssh -i ~/.ssh/orchid_termux_ed25519 -p 8022 u0_a435@192.0.2.20 'cat ~/.termux/boot/start-sshd.log'
```

## Robustness notes

- Tailscale must be reconnected by Android, ideally with Always-on VPN enabled.
- Termux:Boot starts only after Android unlocks enough user storage for Termux.
- Android/Nothing OS battery policy can still delay or kill background processes.
- ADB over Tailscale is now the durable recovery/control path.
- Termux SSH/tmux is convenient state and may need ADB-backed recovery after long idle (#456).

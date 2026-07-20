# Orchid Termux long-idle recovery

Orchid has two separate control channels:

1. **ADB over Tailscale** — durable recovery/control plane at `192.0.2.20:5555`.
2. **Termux SSH/tmux** — comfortable shell/clipboard plane at `192.0.2.20:8022`.

After the patched `adb-auto-enable` work, ADB survives reboot and long idle better than Termux. Termux can still be killed by Android/Nothing OS during long idle even while the phone is plugged in.

## Observed failure mode

After a night on power:

- Tailscale was reachable.
- ADB over Tailscale was reachable.
- `adb shell echo ok`, `input`, and `screencap` worked.
- Termux SSH port `8022` returned `Connection refused`.
- No `sshd` or `tmux` process was visible.
- A later visible Termux app process was caused by launching Termux through ADB during diagnostics, not self-recovery.

Conclusion:

```text
ADB/Tailscale = durable control plane
Termux SSH/tmux = recoverable convenience plane
```

## Layered diagnosis

Run:

```bash
just orchid-check
```

It reports layers separately:

- Tailscale status;
- Tailscale ping;
- ADB shell over `192.0.2.20:5555`;
- Termux app process;
- `sshd` process;
- `tmux` process;
- Android keyguard/lock state;
- SSH port `8022`;
- SSH/tmux probe when the port is reachable.

This avoids reducing every failure to only:

```text
ssh: connect to host 192.0.2.20 port 8022: Connection refused
```

## Recovery command

Default recovery command inside Termux:

```sh
sshd;tmux new -Ad -s phone
```

`sshd` restores SSH. `tmux new -Ad -s phone` creates or reuses the `phone` session.

Override when needed:

```bash
ORCHID_TERMUX_RECOVERY_COMMAND='sshd;tmux new -Ad -s phone' just orchid-termux-recover
```

## Recovery modes

Status only:

```bash
just orchid-termux-recover status
```

Automatic recovery:

```bash
just orchid-termux-recover
```

UI-only fallback:

```bash
just orchid-termux-recover-ui
```

The recovery helper first tries Termux's `RUN_COMMAND` service. On current Orchid this is expected to be blocked for `adb shell` with:

```text
Requires permission com.termux.permission.RUN_COMMAND
```

When `RUN_COMMAND` is blocked, the helper falls back to the ADB UI channel:

1. wake the phone;
2. check if keyguard is locked;
3. open Termux;
4. type the recovery command;
5. press Enter;
6. verify SSH/tmux.

## Lock-state limitation

Android prevents UI typing through the keyguard. Orchid stores the PIN in encrypted sops YAML:

```text
hosts/orchid/secrets/orchid.yaml
```

Render the local ignored runtime env file when needed:

```bash
just orchid-secrets-render
```

This writes:

```text
hosts/orchid/.secrets/android.env
```

A non-secret template is versioned at:

```text
hosts/orchid/.secrets.example/android.env.example
```

The rendered file has shape:

```sh
ANDROID_DEV_PIN=000000
```

The recovery helper tries `hosts/orchid/scripts/unlock.sh` automatically before UI typing. `unlock.sh` auto-renders the local env from sops when it is missing. You can also run it directly:

```bash
just orchid-unlock
```

If the encrypted secret is unavailable or stale, unlock Orchid manually, then rerun:

```bash
just orchid-termux-recover-ui
```

No USB should be needed as long as ADB over Tailscale is still available.

## Validation

After recovery:

```bash
just orchid-check
just orchid-shell whoami
just orchid-shell 'tmux ls'
```

Non-regression for the durable control plane:

```bash
just orchid-adb-status
just orchid-adb-smoke
```

## What this does not solve

This does not make Termux impossible to kill. It makes the failure mode visible and recoverable through the stronger ADB/Tailscale channel.

Long-term improvements may include:

- revisiting Nothing OS battery settings;
- enabling any safe Termux-side external command setting if available;
- building a small signed helper app that declares `com.termux.permission.RUN_COMMAND` if UI fallback is not acceptable.

## Validation note — 2026-07-06

The PIN unlock + UI fallback path was validated from a locked Orchid state:

```bash
just orchid-unlock
just orchid-termux-recover-ui
just orchid-check
just orchid-shell whoami
just orchid-shell 'tmux ls'
just orchid-adb-status
just orchid-adb-smoke
```

Observed result:

- Orchid unlocked through ADB using the local uncommitted PIN env file.
- UI fallback opened Termux and started `/data/data/com.termux/files/usr/bin/sshd`.
- UI fallback recreated/reused tmux session `phone`.
- `192.0.2.20:8022` became reachable again.
- `just orchid-shell whoami` returned `u0_a435`.
- ADB smoke still succeeded.

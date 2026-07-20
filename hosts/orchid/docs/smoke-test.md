# Orchid reproducibility smoke test

The Orchid smoke test proves the Android host is usable from a clean infra workflow and that the important control layers are either healthy or recoverable.

Run from the infra repo root:

```bash
just orchid-smoke
```

For a controlled recovery test that simulates the long-idle failure mode:

```bash
just orchid-smoke --simulate-termux-failure
```

## What it validates

`hosts/orchid/scripts/smoke.sh` checks, in order:

1. Render the sops-backed local Android env:
   - source: `hosts/orchid/secrets/orchid.yaml`
   - target: `hosts/orchid/.secrets/android.env`
2. Tailscale sees Orchid as `orchid` and can ping it through MagicDNS, with `192.0.2.20` as fallback.
3. ADB works over Tailscale at `orchid:5555`, with `192.0.2.20:5555` as fallback.
4. `adb-auto-enable` Web API is reachable at `http://orchid:9093`, with `http://192.0.2.20:9093` as fallback.
5. Orchid can be unlocked through ADB using the rendered PIN if needed.
6. ADB UI/screenshot smoke works and writes:
   - `~/Downloads/orchid-adb-auto-test.png`
7. Termux process, `sshd`, `tmux`, SSH port `8022`, and SSH probes are healthy.
8. If Termux SSH/tmux is unhealthy, recover through ADB using `recover-termux.sh`.
9. `just orchid-shell whoami` / tmux equivalent works through SSH.
10. Termux clipboard bridge works through `termux-clipboard-set`.
11. Final `adb-auto-enable` API status is still healthy.

## Simulated failure mode

`--simulate-termux-failure` intentionally stops Termux `sshd` and the `phone` tmux session through SSH when available, then locks the phone before continuing. The failure is injected after the ADB screenshot step so earlier smoke failures do not unnecessarily break the Termux channel.

Expected recovery path:

```text
ADB/Tailscale stays alive
unlock.sh unlocks Orchid from sops-rendered PIN
recover-termux.sh opens Termux through ADB UI
recover-termux.sh starts sshd and tmux
check.sh confirms SSH/tmux restored
```

A best-effort `EXIT` trap attempts Termux recovery if the script exits while the simulated failure is active. This mirrors the observed long-idle issue where Android/Nothing OS can kill Termux while ADB remains available.

## Expected success marker

```text
OK: Orchid reproducibility smoke passed.
Screenshot: ~/Downloads/orchid-adb-auto-test.png
```

## Non-goals

The smoke test does not make Termux immortal. It proves that when Termux state is lost, the stronger ADB/Tailscale control plane can restore it without USB.

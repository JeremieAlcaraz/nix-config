# Orchid Android runtime runbook

This runbook captures the Android/Nothing OS settings that keep Orchid reachable as an infra host.

Orchid's durable control plane is:

```text
Tailscale -> 192.0.2.20 -> adb-auto-enable -> ADB :5555
```

Termux SSH/tmux is useful, but Android may kill it after long idle. The expected recovery path is ADB/Tailscale + PIN unlock + Termux UI recovery.

## Package map

| Role | Android package | Why it matters |
| --- | --- | --- |
| Tailscale VPN | `com.tailscale.ipn` | Stable network path to `192.0.2.20` |
| Termux shell | `com.termux` | SSH, tmux, shell, clipboard bridge |
| Termux:Boot | `com.termux.boot` | Starts boot scripts after Android user unlock |
| Termux:API | `com.termux.api` | Provides `termux-clipboard-set` |
| adb-auto-enable | `com.tpn.adbautoenable` | Restores ADB TCP `5555` after reboot |

## Tailscale naming

Orchid's Tailscale device name is `orchid`, with MagicDNS `orchid` / `host.tailnet.example` resolving to the stable IP fallback `192.0.2.20`.

The preferred scripted connection path is MagicDNS first, IP fallback second. Validate DNS without requiring the phone to be online:

```bash
tailscale ip orchid
```

If the device name ever drifts again, rename it through the Tailscale devices API:

```text
POST https://api.tailscale.com/api/v2/device/<device-id>/name
{"name":"orchid"}
```

The API token needs the `devices:core` OAuth scope. If API auth is unavailable, use the Tailscale admin console: **Machines -> Nothing Phone / Orchid -> Edit name -> orchid**.

## Guided bootstrap wizard

Use the idempotent setup wizard for first-time setup or repair walkthroughs:

```bash
just orchid-setup-wizard
```

The wizard uses `gum` for nicer prompts when available and falls back to plain shell prompts otherwise. It is intentionally scoped to Orchid and only touches `hosts/orchid` state plus ADB-visible Android settings. For true first bootstrap, use `--usb-only` so network ADB serials such as `orchid:5555` are rejected. For diagnostic runs, use `--skip-termux-refresh` to avoid Termux `pkg update` / `pkg install`. Use `--require-apps` when missing Android packages should be treated as fatal. Offline guardrail behavior is covered by `just orchid-setup-wizard-test`.

If Termux SSH is not reachable yet, it writes a manual bootstrap script under:

```text
hosts/orchid/.work/bootstrap/termux-bootstrap-manual.sh
```

Copy that script into Termux, run it, then rerun the wizard. It is safe to rerun because the Termux bootstrap appends the SSH key only once and recreates `sshd` / `tmux phone` idempotently.

## Manual Android settings checklist

These are phone-side settings. Android does not expose every value through stable ADB APIs, so keep this checklist as the source of truth after OS updates, app reinstalls, or unexplained overnight failures.

### Tailscale

1. Open **Settings -> Network & internet -> VPN**.
2. Select **Tailscale**.
3. Enable **Always-on VPN**.
4. Prefer enabling **Block connections without VPN** only if you are comfortable with all traffic requiring Tailscale availability.
5. Open Android app info for Tailscale and set battery usage to **Unrestricted**.
6. Open Tailscale and verify the device remains logged in to the `host.tailnet.example` tailnet.

Expected result:

```text
192.0.2.20 reachable from marigold
Android connectivity shows VPN:com.tailscale.ipn
```

### Termux family

For each app below, open Android app info and set battery usage to **Unrestricted**:

- Termux
- Termux:Boot
- Termux:API

Also verify:

1. Termux notifications are allowed.
2. Termux is allowed to run in foreground/background.
3. Termux:Boot is installed and has been opened at least once.
4. After reboot, unlock the phone once so Android decrypts user storage and Termux:Boot can run.

Versioned boot script source:

```text
hosts/orchid/termux/boot/start-sshd
```

On-device target:

```text
~/.termux/boot/start-sshd
```

### adb-auto-enable

Open Android app info for **ADB Auto Enable** / package `com.tpn.adbautoenable`:

1. Set battery usage to **Unrestricted** if available.
2. Keep notifications allowed if Android requires a foreground service notification.
3. Do **not** uninstall or clear app data unless you are ready to pair again.
4. Do **not** revoke Android debugging authorizations unless you are ready to pair again.

The pairing persists with the app's generated ADB key. It can be lost if:

- app data is cleared;
- the app is uninstalled;
- debugging authorizations are revoked;
- Android/Nothing OS invalidates ADB authorizations after an update.

## Agent-verifiable runtime check

Run:

```bash
just orchid-runtime-check
```

This reports:

- ADB shell works on `192.0.2.20:5555`;
- required packages are installed;
- device-idle whitelist state;
- app standby buckets;
- Android connectivity reports Tailscale VPN;
- `tun0` has `192.0.2.20`;
- external Tailscale ping works.

Current observed baseline on Orchid:

```text
com.tailscale.ipn: device-idle whitelisted, standby bucket 5
com.termux: device-idle whitelisted, standby bucket 5
com.termux.boot: device-idle whitelisted, standby bucket 5
com.termux.api: device-idle whitelisted, standby bucket 5
com.tpn.adbautoenable: device-idle whitelisted, standby bucket 5
```

This baseline was updated after applying the ADB-visible equivalent of unrestricted/background exemption:

```bash
adb -s 192.0.2.20:5555 shell dumpsys deviceidle whitelist +com.tpn.adbautoenable
adb -s 192.0.2.20:5555 shell am set-standby-bucket com.tpn.adbautoenable active
```

Bucket notes:

- lower values are more active on Android;
- `5` is active on current Orchid;
- if `com.tpn.adbautoenable` falls back to `10` or leaves the whitelist, re-apply the commands above or set Battery to Unrestricted in Android UI.

## Temporary UI sessions

For agent-driven app navigation, screenshots, and long-scroll capture, use a bounded UI session:

```bash
just orchid-ui-session-on
# do UI work
just orchid-ui-session-off
```

`on` does the following:

1. verifies ADB over Tailscale;
2. records the current UI/power state under ignored `.work` state;
3. enables Android stay-awake-while-charging with `svc power stayon true` and extends `screen_off_timeout` to a long session value;
4. unlocks Orchid through the sops-rendered PIN;
5. starts a local keepalive loop that periodically wakes/unlocks the phone if Android still dims or locks during long workflows.

On current Orchid, Android reports this as:

```text
stay_on_while_plugged_in: 15
```

which means stay awake while charging or docked.

`on` stores the previous Android values under ignored local state:

```text
hosts/orchid/.work/ui-session/previous-stay-on
hosts/orchid/.work/ui-session/previous-screen-off-timeout
```

The default long-session screen timeout is 30 minutes (`1800000` ms). Override it for one run with:

```bash
ORCHID_UI_SESSION_SCREEN_OFF_TIMEOUT_MS=3600000 just orchid-ui-session-on
```

The keepalive loop runs every 20 seconds by default. While a UI session is active, this local keepalive may automatically wake and unlock Orchid using the configured PIN. Override the interval with:

```bash
ORCHID_UI_SESSION_KEEPALIVE_INTERVAL_SECONDS=10 just orchid-ui-session-on
```

If setup fails after changing either stay-awake mode or screen timeout, the helper restores the recorded values before exiting. The keepalive PID/log are kept under:

```text
hosts/orchid/.work/ui-session/keepalive.pid
hosts/orchid/.work/ui-session/keepalive.log
```

`off` restores the previous stay-awake and screen timeout values when recorded. If no previous value exists, it safely falls back to disabling stay-awake mode with:

```bash
adb -s 192.0.2.20:5555 shell svc power stayon false
```

Check current state:

```bash
just orchid-ui-session-status
```

Trade-offs:

- useful for long UI sessions where Orchid would otherwise lock between ADB actions;
- keeps the screen awake while charging and temporarily increases the screen timeout, so remember to run `off`;
- does not bypass PIN/security; it only prevents quick sleep after a normal unlock;
- best used while Orchid is plugged in.

## Full validation

Daily / after changes:

```bash
just orchid-smoke
```

After reboot, overnight idle, Android update, or app update:

```bash
just orchid-runtime-check
just orchid-smoke --simulate-termux-failure
```

Expected success marker:

```text
OK: Orchid reproducibility smoke passed.
```

## Recovery runbook

If Tailscale is reachable but Termux SSH is down:

```bash
just orchid-termux-recover
just orchid-check
```

If the phone is locked, this uses the sops-rendered PIN through:

```bash
just orchid-unlock
```

If ADB is down but Tailscale works, open the adb-auto-enable Web UI:

```text
http://192.0.2.20:9093
```

Then try:

```bash
just orchid-adb-switch
adb connect 192.0.2.20:5555
```

If both ADB and Termux SSH are down, use the documented USB fallback in [`adb-auto-enable-runbook.md`](./adb-auto-enable-runbook.md).

## Post-update checklist

After Android/Nothing OS updates or reinstalling any involved app:

1. Run `just orchid-runtime-check`.
2. Run `just orchid-smoke`.
3. If ADB pairing is lost, redo Wireless Debugging pairing with `just orchid-adb-pair <port> <code>`.
4. Re-check battery mode for Tailscale, Termux, Termux:Boot, Termux:API, and adb-auto-enable.
5. Run `just orchid-smoke --simulate-termux-failure` once to prove recovery still works.

## Known limitation

Android/Nothing OS can still kill Termux during long idle. This runbook does not try to make Termux immortal. It ensures:

- Tailscale + ADB remains the durable recovery channel;
- Termux failures are detectable;
- Termux SSH/tmux can be restored without USB while ADB remains available.

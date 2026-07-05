# Orchid adb-auto-enable evaluation

Issue: #451 — Evaluate `adb-auto-enable` as persistent ADB channel for Orchid.

Upstream:

- Repository: <https://github.com/mouldybread/adb-auto-enable>
- Audited commit: `d25f0af3f7bd071c30e96c44bf4325303ca8de8f`
- Latest release observed: `v0.2.6`
- Release APK SHA256: `92d8cb93d55b849dbb616920d98b8762a8adc6dd746215490b7614acd4284a32`

## Why this exists

Termux SSH/tmux is the durable Orchid control plane, but Termux runs as the app uid and cannot perform privileged Android UI operations. On Orchid we observed:

- `/system/bin/input keyevent HOME` fails with `INJECT_EVENTS` permission denial;
- `/system/bin/screencap` fails with capture denied.

For UI automation and screenshots, Orchid needs an `adb shell` channel.

## What adb-auto-enable does

`adb-auto-enable` is an Android APK that tries to keep wireless ADB available without root:

1. user performs a one-time Wireless Debugging pairing through the app web UI;
2. the app stores ADB auth keys in app-private storage;
3. after pairing, it attempts to grant itself `WRITE_SECURE_SETTINGS` through ADB;
4. on boot, a foreground service starts from `BOOT_COMPLETED` / `LOCKED_BOOT_COMPLETED`;
5. the service enables `Settings.Global adb_wifi_enabled`;
6. it discovers the random wireless debugging port via mDNS or scanning;
7. it connects to local ADB and sends `tcpip:5555`;
8. external clients can then attempt `adb connect <orchid-ip>:5555`.

## Code audit notes

Manifest permissions requested:

- `RECEIVE_BOOT_COMPLETED`
- `WRITE_SECURE_SETTINGS`
- `INTERNET`
- `ACCESS_NETWORK_STATE`
- `ACCESS_WIFI_STATE`
- `FOREGROUND_SERVICE`
- `FOREGROUND_SERVICE_DATA_SYNC`
- `POST_NOTIFICATIONS`

Important implementation details:

- Package name: `com.tpn.adbautoenable`.
- Web UI listens on port `9093` via NanoHTTPD.
- Foreground service is `AdbConfigService`.
- Boot receiver starts the service on `BOOT_COMPLETED` and `LOCKED_BOOT_COMPLETED`.
- Initial boot delay in audited source is `30s` despite the README mentioning `60s` in places.
- ADB auth material is stored in app-private files named `adb_key`, `adb_key.pub`, and `adb_cert`.
- Port discovery first tries Android NSD for `_adb-tls-connect._tcp`, then scans selected high ranges.
- Port `5555` availability check is local to the device (`127.0.0.1:5555`).

## Security assessment

This is powerful and risky. If adopted, treat it as an experimental privileged control channel.

Risks:

- ADB on `5555` grants highly privileged access to authorized computers.
- The web UI on `9093` exposes pairing, status, switch and logs endpoints on the network interface.
- The app is a third-party APK, not a system component.
- The upstream README itself warns that this is a stopgap and should only be used on trusted / isolated networks.

Minimum guardrails before adoption:

- no public internet exposure;
- Tailscale and LAN ACLs understood;
- no guest/public Wi-Fi use;
- document rollback;
- keep this separate from the durable Termux SSH/tmux control plane.

## Relationship to #450

#450 tracks the Termux-native `adb-wireless-connect.sh` approach. The two approaches are concurrent implementation candidates:

- `adb-auto-enable`: APK-managed, more autonomous after reboot, larger security surface;
- Termux-native ADB wireless: closer to our SSH/tmux model, less invasive, probably less reboot-persistent.

Current recommendation: evaluate `adb-auto-enable` first because it targets reboot persistence directly. Keep #450 on hold as fallback.

## Trial runbook

A live trial requires either USB ADB or manual APK installation/pairing on Orchid.

From `~/code/infra` with Orchid connected over USB:

```bash
hosts/orchid/scripts/adb-auto-enable-trial.sh install
hosts/orchid/scripts/adb-auto-enable-trial.sh grant
hosts/orchid/scripts/adb-auto-enable-trial.sh status
```

Then on Orchid:

1. open **ADB Auto-Enable**;
2. open Android **Developer options → Wireless debugging**;
3. tap **Pair device with pairing code**;
4. enter the code and port in `http://<orchid-lan-ip>:9093` or the app UI;
5. trigger **Switch to Port 5555 Now**.

From the Mac:

```bash
adb connect 192.0.2.20:5555
adb shell input keyevent HOME
adb shell screencap -p /sdcard/Download/orchid-adb-auto-test.png
adb pull /sdcard/Download/orchid-adb-auto-test.png ~/Downloads/
```

Reboot test:

```bash
adb reboot
sleep 90
adb connect 192.0.2.20:5555
adb shell echo ok
```

## Rollback

```bash
adb disconnect 192.0.2.20:5555 || true
adb shell am force-stop com.tpn.adbautoenable || true
adb uninstall com.tpn.adbautoenable
```

Also disable Wireless Debugging in Android Developer Options if needed.

## Current decision

**Keep experimental.** The code path matches Orchid's need better than Shizuku and better than plain Termux for UI automation, but it has not yet been adopted because a live device trial is required to validate Nothing Phone 3a behavior and the security posture.

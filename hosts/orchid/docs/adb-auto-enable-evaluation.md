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

## Live trial notes — 2026-07-05

Device state:

- Orchid was connected over USB ADB for the initial trial.
- Wi-Fi was enabled but not connected; Orchid was reachable over Tailscale/mobile data.

Commands run:

```bash
hosts/orchid/scripts/adb-auto-enable-trial.sh install
hosts/orchid/scripts/adb-auto-enable-trial.sh grant
adb shell am start -n com.tpn.adbautoenable/.MainActivity
curl http://192.0.2.20:9093/api/status
```

Observed status after install/grant:

```json
{"lastStatus":"Not run yet","lastPort":-1,"isPaired":false,"hasPermission":true,"adb5555Available":false}
```

Confirmed:

- APK installs successfully on Nothing Phone 3a.
- `WRITE_SECURE_SETTINGS` can be granted via USB ADB.
- App service starts and Web UI/API is reachable over Tailscale at `http://192.0.2.20:9093`.
- The Web UI correctly reports `hasPermission=true`.

Important limitation observed:

- With Wi-Fi not connected, the app's ADB discovery reports device IP `0.0.0.0` and cannot find the Wireless Debugging port.
- This is consistent with the upstream design: it relies on Android Wi-Fi state and Wireless Debugging, not just Tailscale/mobile data.

Log excerpt:

```text
Web API: Looking for mDNS service on device IP: 0.0.0.0
mDNS discovery timed out after 10 seconds
Web API: Could not find ADB port
```

A manual USB fallback did work:

```bash
adb tcpip 5555
adb connect 192.0.2.20:5555
hosts/orchid/scripts/adb-auto-enable-trial.sh smoke
```

This confirmed that once ADB is listening on `5555`, Tailscale can carry the ADB connection and `adb shell input` / `screencap` work. The smoke test wrote:

```text
~/Downloads/orchid-adb-auto-test.png
```

However, this manual `adb tcpip 5555` success is **not** proof that `adb-auto-enable` will restore `5555` after reboot. The app still needs a Wi-Fi-backed Wireless Debugging pairing/discovery path for autonomous boot configuration.

## Current decision

**Keep experimental / promising, not adopted yet.**

The code path matches Orchid's need better than Shizuku and better than plain Termux for UI automation, and the APK installs/runs on Orchid. But full adoption requires one more live validation with Orchid connected to Wi-Fi:

1. pair the app through Wireless Debugging;
2. let the app switch to `5555`;
3. reboot;
4. verify `adb connect 192.0.2.20:5555` works without USB.

## Patch trial — 2026-07-05

Issue #452 produced an experimental upstream patch stored in this repo as:

```text
hosts/orchid/patches/adb-auto-enable-orchid-localhost.patch
```

Patch intent:

- allow `adb-auto-enable` to continue even when Android Wi-Fi IP is `0.0.0.0`;
- accept an mDNS-discovered ADB service port even when the reported service host is not equal to the Wi-Fi IP;
- try local ADB candidate hosts first: `127.0.0.1`, `localhost`, then Wi-Fi IP when valid;
- try legacy `5555` before scanning high Wireless Debugging ports;
- keep Tailscale as the external stable path (`192.0.2.20:5555`).

Build environment used on marigold:

```bash
brew install openjdk@17 android-commandlinetools
export JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home
export ANDROID_HOME=/opt/homebrew/share/android-commandlinetools
export ANDROID_SDK_ROOT=$ANDROID_HOME
sdkmanager 'platforms;android-34' 'build-tools;34.0.0'
cd /tmp/orchid-adb-auto-enable
./gradlew assembleDebug
```

Live patch result:

- Patched debug APK builds successfully.
- Patched debug APK installs on Orchid.
- `WRITE_SECURE_SETTINGS` can be granted after install.
- `/api/switch` no longer gets blocked by `deviceIP=0.0.0.0`.
- The patched app discovers the mDNS Wireless Debugging port despite `deviceIP=0.0.0.0`:

```text
Found usable ADB service host=172.26.165.175, deviceIP=0.0.0.0, Port: 34755
Web API: Found ADB on port 34755, switching to 5555...
```

Remaining blocker:

```text
switchToPort5555: Failed to switch to port 5555
java.io.IOException: Connection failed
```

Likely cause: after reinstalling the debug APK, the app generated a new private ADB key and that key has not yet been paired/authorized through Android Wireless Debugging. The patch fixes discovery; it does not remove Android's ADB auth requirement.

Next validation step:

1. unlock Orchid;
2. open **Developer options → Wireless debugging → Pair device with pairing code**;
3. open `http://192.0.2.20:9093`;
4. enter the pairing code + pairing port;
5. trigger `/api/switch` again;
6. verify `adb connect 192.0.2.20:5555`;
7. reboot and re-test without USB.

Current #452 decision: **partially viable, pending pairing/reboot validation**. The app can be patched for Tailscale-first discovery, but adoption depends on successful self-pair + post-reboot restore.

## Reboot validation — 2026-07-05

After pairing the patched APK through Wireless Debugging and triggering the port switch, Orchid was rebooted and tested without USB.

Validation commands from marigold:

```bash
tailscale ping --until-direct=false -c 3 192.0.2.20
adb disconnect 192.0.2.20:5555 || true
adb connect 192.0.2.20:5555
adb -s 192.0.2.20:5555 shell echo ok
adb -s 192.0.2.20:5555 shell input keyevent HOME
adb -s 192.0.2.20:5555 shell screencap -p /sdcard/Download/orchid-reboot-test.png
adb -s 192.0.2.20:5555 pull /sdcard/Download/orchid-reboot-test.png ~/Downloads/orchid-reboot-test.png
```

Observed result:

```text
connected to 192.0.2.20:5555
ok
~/Downloads/orchid-reboot-test.png: PNG image data, 1080 x 2392
```

Decision for #452: **patch viable**.

The patched `adb-auto-enable` path restores ADB `5555` after reboot and allows UI automation / screenshots through the stable Tailscale IP. Next work should package this path cleanly, decide where the fork/build lives, and expose safe `just orchid-adb-*` helpers.

## Packaging decision — 2026-07-06

The patched Android project now lives in its own Gitea repository instead of only in `/tmp`:

```text
http://host.tailnet.example:3000/jeremiealcaraz/adb-auto-enable-orchid
```

Pinned commits are declared in `hosts/orchid/facts.json`:

```text
upstream commit: d25f0af3f7bd071c30e96c44bf4325303ca8de8f
patched commit:  a8974a0a3dd673803c2252dedf68ae9065a6132b
```

The infra build helper verifies that the diff between those two commits exactly matches the versioned patch:

```text
hosts/orchid/patches/adb-auto-enable-orchid-localhost.patch
```

This keeps the full Android source out of `infra` while still making Orchid's selected version declarative and reproducible.

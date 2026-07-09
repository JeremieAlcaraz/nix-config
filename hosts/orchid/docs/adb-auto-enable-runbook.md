# Orchid adb-auto-enable runbook

Orchid uses a patched `adb-auto-enable` APK to restore Android ADB on TCP port `5555` and expose it through the phone's Tailscale MagicDNS name, with the stable IP as fallback:

```text
orchid:5555
192.0.2.20:5555
```

This is the durable UI automation/control channel for `input`, `screencap`, screenshots, and recovery tasks. Termux SSH is still useful, but it may be killed during long idle and should be treated as recoverable state.

## Source ownership

We keep the Android app source in a dedicated Gitea repo instead of vendoring the complete app inside `infra`:

```text
http://host.tailnet.example:3000/jeremiealcaraz/adb-auto-enable-orchid
```

Pinned facts live in [`../facts.json`](../facts.json):

```json
{
  "adb_auto_enable": {
    "upstream_repo": "https://github.com/mouldybread/adb-auto-enable.git",
    "upstream_commit": "d25f0af3f7bd071c30e96c44bf4325303ca8de8f",
    "repo_ssh": "gitea@dandelion:jeremiealcaraz/adb-auto-enable-orchid.git",
    "patched_commit": "a8974a0a3dd673803c2252dedf68ae9065a6132b",
    "patch_path": "patches/adb-auto-enable-orchid-localhost.patch"
  }
}
```

`infra` remains the declarative orchestrator. The app source lives in its own repo. The patch is also stored in `infra` and the build script verifies that the fork diff matches it exactly.

## Versioned patch

The Orchid/Tailscale patch is versioned here:

```text
hosts/orchid/patches/adb-auto-enable-orchid-localhost.patch
```

The patch changes `adb-auto-enable` to:

- continue when Android reports Wi-Fi/device IP as `0.0.0.0`;
- accept mDNS-discovered Wireless Debugging ports even when the service host does not equal the Wi-Fi IP;
- prefer local ADB candidates (`127.0.0.1`, `localhost`) before Wi-Fi IP;
- try legacy ADB port `5555` before high Wireless Debugging port scanning.

## Build

From the infra repo root:

```bash
just orchid-adb-build
```

This runs:

```bash
hosts/orchid/scripts/adb-auto-enable-build.sh
```

It will:

1. clone the pinned Gitea repo into `hosts/orchid/.work/adb-auto-enable`;
2. checkout the pinned patched commit;
3. generate the full diff between the upstream commit and patched commit;
4. compare that generated diff to `hosts/orchid/patches/adb-auto-enable-orchid-localhost.patch`;
5. fail if the fork contains any untracked change outside the versioned patch;
6. build the APK with Gradle;
7. copy the generated APK and SHA256 into `hosts/orchid/.work/apks/`.

Generated artifacts are ignored by Git:

```text
hosts/orchid/.work/
```

Expected local dependencies on marigold:

```bash
brew install openjdk@17 android-commandlinetools
export JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home
export ANDROID_HOME=/opt/homebrew/share/android-commandlinetools
export ANDROID_SDK_ROOT=$ANDROID_HOME
sdkmanager 'platforms;android-34' 'build-tools;34.0.0'
```

## Install or upgrade

Default install target is Orchid over Tailscale:

```bash
just orchid-adb-install
```

For first bootstrap or USB recovery, pass a serial:

```bash
just orchid-adb-install --serial 00142153R000015
```

The install helper uses:

```bash
adb install -r <apk>
```

`-r` preserves app data, including the app-generated ADB private key and pairing state.

Do **not** uninstall the app or clear app data unless you are ready to pair again.

## Pairing

Pairing is only needed when Android does not already trust the app's ADB key.

On the phone:

1. unlock Orchid;
2. open **Developer options → Wireless debugging**;
3. tap **Pair device with pairing code**;
4. keep the screen open.

From infra:

```bash
just orchid-adb-pair <pairing-port> <pairing-code>
```

Example:

```bash
just orchid-adb-pair 38135 469850
```

Then switch to port `5555`:

```bash
just orchid-adb-switch
```

The pairing code and port are temporary. The persistent part is Android trusting the app's generated ADB key.

Pairing can be lost if:

- the app is uninstalled;
- app data is cleared;
- Android developer options revoke debugging authorizations;
- the app's key files are regenerated;
- a future Android/Nothing OS update invalidates ADB authorizations.

## Status, switch, logs

```bash
just orchid-adb-status
just orchid-adb-switch
just orchid-adb-logs
```

The Web API is served by the phone at:

```text
http://orchid:9093
http://192.0.2.20:9093  # fallback
```

## Smoke test

```bash
just orchid-adb-smoke
```

This validates:

- `adb connect orchid:5555` with `192.0.2.20:5555` fallback;
- `adb shell input keyevent HOME`;
- `adb shell screencap`;
- pulling the screenshot to `~/Downloads/orchid-adb-auto-test.png`.

Manual equivalent:

```bash
adb connect orchid:5555 || adb connect 192.0.2.20:5555
adb -s orchid:5555 shell echo ok
adb -s orchid:5555 shell input keyevent HOME
adb -s orchid:5555 shell screencap -p /sdcard/Download/orchid-adb-auto-test.png
adb -s orchid:5555 pull /sdcard/Download/orchid-adb-auto-test.png ~/Downloads/orchid-adb-auto-test.png
```

## Reboot validation

After reboot, wait for Tailscale to reconnect, then run:

```bash
tailscale ping --until-direct=false -c 3 orchid || tailscale ping --until-direct=false -c 3 192.0.2.20
adb connect orchid:5555 || adb connect 192.0.2.20:5555
adb -s orchid:5555 shell echo ok
just orchid-adb-smoke
```

This passed on 2026-07-05. Evidence is recorded in [`adb-auto-enable-evaluation.md`](./adb-auto-enable-evaluation.md).

## Rollback / USB fallback

If the patched APK fails, use USB ADB:

```bash
adb devices
adb tcpip 5555
adb connect orchid:5555 || adb connect 192.0.2.20:5555
```

To remove the app:

```bash
hosts/orchid/scripts/adb-auto-enable-trial.sh rollback
```

Rollback uninstalls the package and therefore removes app data. Pairing will be required again if the app is reinstalled.

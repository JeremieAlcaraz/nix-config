# Lavender Android builder

Lavender is a native Linux build boundary for Android-producing projects. It handles Kotlin/Gradle, Jetpack Compose, Flutter Android and Expo/React Native Android without moving interactive development away from Marigold.

## Execution model

- Native Debian LXC; no Docker, Podman or nested runner containers.
- Nix 2.35.1 installed from the checksum-pinned official release so projects such as MimiFit can use current repository-owned `flake.nix` toolchains.
- Persistent Gradle, Nix, npm and Pub caches survive source resynchronization.
- Gitea `act_runner` uses host mode with capacity `1`.
- Heavy commands pass through `run-locked.sh`; a capacity conflict exits immediately with code `75` and a stable `capacity busy` diagnostic.
- `run-managed.sh` owns one registered process group per request; `cancel-build.sh` lets the client terminate every descendant after an SSH interruption, cancellation or timeout.
- Android emulators, ADB installs and iOS builds are outside this host.

## MimiFit profiles

| Profile | Command | Timeout |
| --- | --- | ---: |
| `mimifit-test` | `:app:testLabUnitTest :app:compileLabAndroidTestKotlin` | 30 min |
| `mimifit-debug` | `:app:assembleDebug` | 45 min |
| `mimifit-lab` | `:app:assembleLab` | 45 min |
| `mimifit-lab-test-apks` | `:app:assembleLab :app:assembleLabAndroidTest` | 45 min |
| `mimifit-lint` | one `:app:lintDebug` attempt | 20 min |

The lint profile never retries automatically. A timeout is reported as a failure so an agent cannot waste another thirty minutes repeating a wedged lint task.

Each profile enters `nix develop` before invoking Gradle, matching MimiFit's repository contract. Fixed MimiFit profiles use `--no-daemon` so a Gradle daemon cannot inherit the SSH channel or survive a cancelled request. Gradle distributions and dependency caches remain under `/var/lib/android-builder/caches/gradle`.

## Project-owned profiles

Other repositories provide an executable `scripts/lavender-build.sh`. Named profiles use `project-<name>` and forward `<name>` as the script's first argument under the same two-hour timeout and global build lock. For example, `project-test`, `project-lint`, and `project-debug` dispatch `test`, `lint`, and `debug`. The legacy `project` profile remains available for scripts with a default action.

The project remains responsible for pinning its JDK, Android SDK/NDK, Flutter, Node and Expo versions through its own flake or equivalent checked-in environment declaration. Artifact-producing profiles copy their final files under repository-root `dist/`; the generic wrapper retrieves that directory only when `artifact-mode=pull`.

## Runtime paths

- declaration: `/opt/android-builder`
- workspaces: `/var/lib/android-builder/workspaces`
- caches: `/var/lib/android-builder/caches`
- manual artifacts: copied back to `<source>/.lavender-artifacts/<profile>/`
- runner work: `/var/lib/android-builder/runner-work`
- runner registration: `/opt/android-builder/data/.runner`
- runner secret env: `/opt/android-builder/runner.env`

## Gitea runner labels

```text
android-builder
android
kotlin
gradle
flutter-android
expo-android
```

Profiles invoke heavy commands through `/opt/android-builder/run-managed.sh` and `/opt/android-builder/run-locked.sh`. Release signing is deliberately deferred until a separate secret and trust-boundary review.

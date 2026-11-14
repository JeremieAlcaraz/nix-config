# Lavender — Android build host

`lavender` is the dedicated Daisy LXC for resource-intensive Android builds. Marigold remains the interactive development machine; Lavender owns compilation, unit tests, lint and APK/AAB production.

## Identity

- Hypervisor: `daisy`
- CTID: `135`
- Runtime: native Debian 12 LXC
- Resources: 8 vCPU, 12 GiB RAM, 2 GiB swap, 160 GiB local ZFS
- Workload: [`services/android-builder/`](./services/android-builder/)
- Gitea runner: `daisy-android-builder`, capacity 1
- Tailscale identity: `host.tailnet.example`

## Boundaries

Lavender supports Kotlin/Gradle, Jetpack Compose, Flutter Android and Expo/React Native Android. Project repositories own exact toolchain versions. MimiFit uses its mandatory `flake.nix`; Lavender supplies Nix and preserves the resulting Nix and Gradle caches.

The host deliberately excludes:

- Android emulators;
- ADB installation or device mutation;
- iOS/Xcode builds;
- release signing secrets in phase one;
- Docker, Podman and nested job containers.

## Safe commands

```bash
just host-provision lavender        # dry-run
just host-apply lavender            # dry-run
just host-check lavender            # read-only live check
just lavender-build ~/code/mimifit mimifit-test none   # build/test only
just lavender-build ~/code/mimifit mimifit-debug pull # build and retrieve APK
just lavender-build ~/code/mimifit mimifit-lint none
just lavender-build ~/code/phone-snippet project-test none
just lavender-build ~/code/crosspaste-android project-debug pull
```

`lavender-build` synchronizes the current checkout, including uncommitted changes, but excludes local build outputs and dependency caches. The optional third argument is `none` (build-only) or `pull` (retrieve artifacts; backward-compatible default). Manual pull artifacts return under `.lavender-artifacts/<profile>/`.

Non-MimiFit projects own `scripts/lavender-build.sh`. A profile such as `project-test`, `project-lint`, or `project-debug` forwards the suffix to that script. Project artifacts are staged under repository-root `dist/` so the generic wrapper can retrieve them without framework-specific assumptions.

Pi's `android_remote_build` tool calls `hosts/lavender/scripts/build.sh` with a unique build ID and a per-build destination. It returns status, duration, logs and a SHA-256 artifact manifest. Pull destinations and known remote output locations are cleared before each attempt so a failed or empty build cannot expose a stale APK.

Provisioning, apply, Notion synchronization and any future release-signing setup remain separate approval boundaries.

Live provisioning and MimiFit cold/warm build evidence are recorded in [`docs/history/certifications/2026-07-29-lavender-builder.md`](../../docs/history/certifications/2026-07-29-lavender-builder.md).

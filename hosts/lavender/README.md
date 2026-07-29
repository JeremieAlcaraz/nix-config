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
just lavender-build ~/code/mimifit mimifit-test
just lavender-build ~/code/mimifit mimifit-debug
just lavender-build ~/code/mimifit mimifit-lint
```

`lavender-build` synchronizes the current checkout, including uncommitted changes, but excludes local build outputs and dependency caches. Artifacts return under `.lavender-artifacts/<profile>/` in the source repository.

Provisioning, apply, Notion synchronization and any future release-signing setup remain separate approval boundaries.

Live provisioning and MimiFit cold/warm build evidence are recorded in [`docs/inventory/LAVENDER-BUILDER-VALIDATION-2026-07-29.md`](../../docs/inventory/LAVENDER-BUILDER-VALIDATION-2026-07-29.md).

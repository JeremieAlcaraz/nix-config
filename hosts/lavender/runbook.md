# Runbook — Lavender Android builder

## Purpose

Move expensive Android compilation away from Marigold while keeping editing, hot reload, emulators and physical-device operations local.

## Repository-first lifecycle

1. Validate and commit `hosts/lavender/`.
2. Push the declaration before provisioning.
3. Provision CT135 only after explicit runtime approval.
4. Apply the native build runtime with a runner registration env file.
5. Run the MimiFit cold-cache test once, then compare a warm-cache run.
6. Create the Notion Machines page through the separate reviewed sync workflow.

## Safe operations

```bash
just host-provision lavender
just host-apply lavender
just host-check lavender
```

Runtime provisioning requires an auth-key file and explicit approval:

```bash
LXC_TAILSCALE_AUTHKEY_FILE=/secure/tailscale-authkey \
just host-provision lavender apply
```

Runtime convergence requires a mode-0600 Gitea runner environment file:

```bash
HOST_RUNTIME_ENV_FILE=/secure/lavender-runner.env \
just host-apply lavender apply
```

## MimiFit workflow

The first non-destructive smoke is the repository-specific unit-test task:

```bash
just lavender-build ~/code/mimifit mimifit-test none
```

The `none` mode performs a real remote build/test but does not create or retrieve an artifact directory. The command runs exactly one bounded attempt of:

```bash
nix develop -c bash -c 'cd android && ./gradlew --no-watch-fs :app:testLabUnitTest'
```

Build an APK without installing it:

```bash
just lavender-build ~/code/mimifit mimifit-debug pull
```

Run lint only when needed:

```bash
just lavender-build ~/code/mimifit mimifit-lint none
```

Lint has a 20-minute timeout and no automatic retry. A timeout is evidence to investigate, not permission to repeat the same expensive task.

## Project-owned workflow

Non-MimiFit projects commit an executable `scripts/lavender-build.sh` and expose named actions through `project-<name>`:

```bash
just lavender-build ~/code/crosspaste-android project-test none
just lavender-build ~/code/phone-snippet project-lint none
just lavender-build ~/code/create-t3-turbo project-debug pull
```

Lavender strips the `project-` prefix and passes `test`, `lint`, or `debug` as the script's first argument. Each project enters its own checked-in toolchain environment. Artifact-producing actions copy outputs to repository-root `dist/`; `none` never retrieves them, while `pull` verifies and copies them under `.lavender-artifacts/<profile>/`.

## Structured agent tool

Pi exposes `android_remote_build` with `projectPath`, `profile`, `artifactMode`, optional `destination`, and optional `timeoutSeconds`. The tool:

- creates a unique `buildId`;
- writes logs and structured result JSON under `~/code/agents/harness/pi/runtime/android-builds/`;
- uses a unique destination by default for pull mode;
- verifies every retrieved file with size and SHA-256;
- returns no artifacts for failed, timed-out, cancelled or unavailable builds;
- never falls back to a local build and never performs a device operation.

The build wrapper removes the requested local destination and known remote output/report directories before a pull-mode attempt. This is required provenance hygiene: an old APK must never be mistaken for the current build.

## Data safety

Lavender never executes `adb install`, `adb uninstall`, `installDebug`, `installRelease`, `pm clear` or another device-mutating operation. MimiFit APK creation is non-destructive; installation remains governed by MimiFit's explicit `OUI INSTALL` procedure on Marigold.

## Cache policy

Disposable caches live under `/var/lib/android-builder/caches`. Workspaces live under `/var/lib/android-builder/workspaces`. Remove a cache only after measuring disk pressure and confirming no build is active.

```bash
ssh root@lavender 'df -h /var/lib/android-builder; du -sh /var/lib/android-builder/caches/* 2>/dev/null'
```

Never delete `/nix/store` manually. Use Nix garbage collection only through a separately reviewed maintenance operation.

## Troubleshooting

### Build lock is busy

Another manual or CI build is running. Do not bypass `/run/lock/android-builder.lock`; wait or inspect the active job.

### Runner does not start

```bash
ssh root@lavender 'systemctl status android-builder-runner.service --no-pager -l'
ssh root@lavender 'journalctl -u android-builder-runner.service -n 120 --no-pager'
```

Verify memory/disk capacity and the runtime env without printing its token:

```bash
ssh root@lavender '/opt/android-builder/check-capacity.sh'
ssh root@lavender 'test "$(stat -c %a /opt/android-builder/runner.env)" = 400'
```

### Cold build is slow

A first build may populate the Nix store, Gradle wrapper and Maven dependencies. Record cold and warm timings separately. Do not compensate with repeated lint or full-suite retries.

## Recovery

Lavender has no authoritative data. Recreate the CT, apply the workload, provide a fresh Gitea registration token and rerun the required builds. Artifacts must live on Marigold or Gitea, never only inside Lavender.

Destruction is intentionally absent and always requires explicit approval.

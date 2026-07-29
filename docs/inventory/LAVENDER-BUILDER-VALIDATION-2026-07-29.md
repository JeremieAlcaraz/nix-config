# Lavender Android builder validation — 2026-07-29

Issue: [#648](http://host.tailnet.example:3000/jeremiealcaraz/infra/issues/648)

## Result

Lavender is active as Daisy CT135 and successfully builds the current uncommitted MimiFit checkout away from Marigold.

Validated runtime boundary:

- Proxmox node: `daisy`
- CTID/hostname: `135` / `lavender`
- resources: 8 vCPU, 12 GiB RAM, 2 GiB swap, 160 GiB local ZFS
- isolation: unprivileged LXC, nesting and `/dev/net/tun`, no Docker or Podman
- access: Tailscale SSH as `host.tailnet.example`
- runner: `daisy-android-builder`, native `act_runner` v0.2.12, capacity 1
- Nix: checksum-pinned official 2.35.1 multi-user installation
- build environment: MimiFit repository-owned flake, JDK 17, Android API/build-tools 36

The temporary provisioning auth key was short-lived, one-off, non-ephemeral for the durable device, never printed, and revoked or already consumed after join. The Gitea registration token was transferred through a temporary mode-0600 file and removed locally after apply.

## MimiFit validation

No ADB installation, package replacement, emulator, phone operation or personal-data mutation occurred.

### Targeted unit-test profile

Command:

```bash
just lavender-build ~/code/mimifit mimifit-test
```

Remote Gradle task:

```text
:app:testLabUnitTest
```

Results:

- cold Gradle execution after toolchain bootstrap: **4 min 47 s**
- warm Gradle execution: **1 min 53 s**
- warm end-to-end rsync + Nix shell + Gradle + artifact retrieval: **2 min 9 s**
- status: `BUILD SUCCESSFUL`
- warm tasks: 13 executed, 24 up-to-date

### Debug APK profile

Command:

```bash
just lavender-build ~/code/mimifit mimifit-debug
```

Remote Gradle task:

```text
:app:assembleDebug
```

Results:

- Gradle execution: **2 min 35 s**
- end-to-end execution: **3 min 9 s**
- status: `BUILD SUCCESSFUL`
- local artifact: `.lavender-artifacts/mimifit-debug/android/app/build/outputs/apk/debug/MimiFit-debug.apk`
- size: approximately 47 MiB
- SHA-256: `860571041b23fe92612ab25a07a3a241d523cf25a1e38e41f0c37d83d73388f7`

The APK was produced and copied back to Marigold but was not installed.

## Resource state after validation

Observed after the builds:

- Nix store: approximately 3.3 GiB before the full MimiFit shell finished populating, then larger as Android dependencies arrived
- Android builder cache: approximately 1.1 GiB before the final builds
- MimiFit remote workspace: approximately 271 MiB before final outputs
- no swap use observed during provisioning checks
- `android-builder-runner.service`, `nix-daemon.service` and `nix-daemon.socket` active
- host check: `just host-check lavender` passed

## Fail-closed corrections discovered

The live rollout exposed and fixed repository/provider assumptions before validation completed:

1. Proxmox provider SSH targets now explicitly use `root@<node>` rather than inheriting the Marigold username.
2. Durable servers can use short-lived one-off non-ephemeral Tailscale auth keys.
3. Generic LXC provisioning extracts the final provider JSON from mixed `pct create` progress output.
4. Proxmox tag drift compares membership rather than presentation order.
5. Fresh Tailscale hosts use Tailscale-aware checks and safe first-use rsync host-key handling.
6. Marigold's legacy rsync transport avoids unsupported `--chown` and normalizes remote ownership explicitly.
7. Lavender installs a current pinned Nix because Debian 12's Nix 2.8 cannot evaluate MimiFit's current nixpkgs lock.

## Remaining boundaries

- Release signing remains deferred to [#649](http://host.tailnet.example:3000/jeremiealcaraz/infra/issues/649).
- Flutter and Expo repositories should add project-owned `scripts/lavender-build.sh` profiles before their first production build.
- Android installation remains governed by MimiFit's explicit `OUI INSTALL` safety flow on Marigold.

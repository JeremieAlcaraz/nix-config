# j12z Acacia Mutagen host prerequisites

This document records the host-level boundary for the j12zdotcom Acacia runtime mirror workflow.

## Roles

```text
Marigold = editing, pi, git, Mutagen daemon
Acacia   = runtime mirror endpoint, process-compose/HMR
Gitea    = official history
```

The user command lives in `dotfiles`:

```bash
j12z-sync start
j12z-sync status
j12z-sync monitor
j12z-sync stop
```

This repository only owns the host prerequisites.

## Marigold

Mutagen is installed from `dotfiles/Brewfile` because it is part of Jérémie's interactive Marigold developer toolchain, alongside tools such as `sesh`, `tmux`, `lazygit`, `pnpm`, and `bun`.

This repository documents the host expectation, but does not install Mutagen in `nix/home/marigold.nix` for now. The Homebrew version (`mutagen-io/mutagen/mutagen`) is the version validated by the `j12z-sync` workflow.

Daemon startup policy:

- `j12z-sync` runs `mutagen daemon start`, which is idempotent.
- We intentionally do **not** register the daemon with launchd here yet.
- If automatic login startup becomes necessary later, evaluate:

  ```bash
  mutagen daemon register
  ```

  and move that decision into the Darwin/Home Manager layer.

## Acacia

Acacia is not currently a NixOS host; its provisioning lives under `hosts/acacia/`.

Required endpoint state:

```text
/srv/j12zdotcom/repo
```

The directory must exist and be writable by the SSH user used by Marigold (`ubuntu` at the time of writing). It is a runtime mirror, not the source of truth.

## Mutagen remote agent caveat

During validation, Mutagen 0.18.x occasionally copied its remote agent to Acacia without the executable bit and failed with:

```text
.mutagen-agent*: Permission denied
```

The dotfiles `j12z-sync start` command currently works around this with a short-lived remote chmod loop before creating the session.

This is intentionally documented here because the long-term fix belongs to host provisioning if the issue persists.

## Non-goals

- Do not install the full Marigold editor/pi DX on Acacia.
- Do not implement `j12z-sync` here; it belongs in dotfiles.
- Do not make Acacia a Git working environment for this workflow.

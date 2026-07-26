#!/usr/bin/env bash
# check-hm-scope.sh — guard Home Manager vs Dotbot ownership boundaries.
#
# This is a static regression check for Marigold's HM/Dotbot split:
# - xdg.configFile may only contain the small allowlist below.
# - root zsh files must not be reintroduced as home.file entries.
# Dotbot owns editable application dotfiles such as gh, ripgrep, starship,
# bat, fd, nvim, wezterm, tmux, yazi, sesh, television, zsh, hammerspoon,
# doom and emacs.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MARIGOLD_NIX="${REPO_ROOT}/nix/home/marigold.nix"

python3 - "${MARIGOLD_NIX}" <<'PY'
import re
import sys
from pathlib import Path

path = Path(sys.argv[1])
text = path.read_text().splitlines()

ALLOWED_XDG_CONFIG_KEYS = {
    "nix-test.txt",
    "raycast/scripts",
    "git/ignore",
    "glow/glow.yml",
    "keyboardcowboy",
    "nushell/env.nu",
    "nushell/config.nu",
    "nushell/broot.nu",
    "fish/conf.d/broot.fish",
    "navi/config.yaml",
    "navi/config.toml",
    "navi/cheats",
    "broot/conf.hjson",
    "broot/verbs.hjson",
    "git/templates/hooks/pre-commit",
    "git/templates/hooks/commit-msg",
    "git/templates/hooks/prepare-commit-msg",
}

FORBIDDEN_HOME_FILE_KEYS = {
    ".zshenv",
    ".zprofile",
    ".zshrc",
}

# These are examples of Dotbot-owned config roots. They are not matched as
# free-form text because comments and activation safety nets may mention them;
# ownership is enforced through xdg.configFile/home.file declarations only.
DOTBOT_OWNED_HINTS = sorted({
    "gh", "ripgrep", "starship.toml", "bat/themes", "fd/ignore",
    "nvim", "wezterm", "tmux", "yazi", "sesh", "television",
    "zsh", "hammerspoon", "doom", "emacs",
})


def collect_attrset_keys(start_marker: str):
    in_block = False
    depth = 0
    keys = []
    for line_no, line in enumerate(text, start=1):
        if not in_block and start_marker in line:
            in_block = True
            depth = line.count("{") - line.count("}")
            continue
        if not in_block:
            continue

        stripped = line.lstrip()
        if not stripped.startswith("#"):
            match = re.match(r'\s*"([^"]+)"\s*(?:=|\.)', line)
            if match:
                keys.append((line_no, match.group(1)))

        depth += line.count("{") - line.count("}")
        if depth <= 0:
            break
    return keys

errors = []

xdg_keys = collect_attrset_keys("xdg.configFile = {")
for line_no, key in xdg_keys:
    if key not in ALLOWED_XDG_CONFIG_KEYS:
        errors.append(
            f"{path}:{line_no}: xdg.configFile.\"{key}\" is outside the HM scope allowlist. "
            "If this is an editable dotfile, keep it in Dotbot; otherwise update scripts/check-hm-scope.sh with the rationale."
        )

home_file_keys = collect_attrset_keys("home.file = {")
for line_no, key in home_file_keys:
    if key in FORBIDDEN_HOME_FILE_KEYS:
        errors.append(
            f"{path}:{line_no}: home.file.\"{key}\" is Dotbot-owned and must not be reintroduced in HM."
        )

if errors:
    print("Home Manager scope check failed:\n", file=sys.stderr)
    for err in errors:
        print(f"- {err}", file=sys.stderr)
    print("\nDotbot-owned hints: " + ", ".join(DOTBOT_OWNED_HINTS), file=sys.stderr)
    sys.exit(1)

print(f"[OK] Home Manager scope check passed for {path}")
PY

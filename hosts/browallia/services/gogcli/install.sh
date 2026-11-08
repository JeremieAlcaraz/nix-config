#!/usr/bin/env bash
set -euo pipefail
# Installation initiale uniquement ; ne remplace jamais un runtime existant.
mode="${1:-dry-run}"
source_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
repo="${HOME}/c/gogcli"
commit=32de059716de3be12a6ce4fa711643fc42fcf6ed
archive="${BROWALLIA_JUST_ARCHIVE:-/tmp/browallia-just-1.58.0.tar.gz}"
expected=4a5cc2f53e6f0f8c59092a6cc38291eb729d46a7dd95d3ae582008881b84931d
[[ "$mode" == dry-run || "$mode" == apply ]] || { echo 'Usage: install.sh [dry-run|apply]' >&2; exit 2; }
[[ "$(git -C "$repo" rev-parse HEAD)" == "$commit" ]] || { echo 'Unexpected gogcli source commit' >&2; exit 2; }
[[ -z "$(git -C "$repo" status --porcelain --untracked-files=normal)" ]] || { echo 'gogcli source checkout must be clean' >&2; exit 2; }
[[ -f "$archive" && "$(shasum -a 256 "$archive" | cut -d ' ' -f 1)" == "$expected" ]] || { echo 'just archive missing or checksum mismatch' >&2; exit 2; }
printf '%s\n' 'Target: jeremie@browallia; install ~/code/gogcli and /usr/local/bin/just; no service restart; existing files are never replaced.'
[[ "$mode" == apply ]] || exit 0
work="$(mktemp -d "${TMPDIR:-/tmp}/browallia-gogcli.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$work/pkg/bin" "$work/pkg/ops/scripts"
(cd "$repo" && GOTOOLCHAIN=auto GOOS=linux GOARCH=amd64 CGO_ENABLED=0 go build -o "$work/pkg/bin/gog" ./cmd/gog)
tar -xzf "$archive" -C "$work" just
install -m 0755 "$work/just" "$work/pkg/bin/just"
install -m 0755 "$source_dir/gog-profile" "$work/pkg/ops/scripts/gog-profile"
install -m 0755 "$source_dir/import-recovery.py" "$work/pkg/ops/scripts/import-recovery.py"
install -m 0755 "$source_dir/import-client.py" "$work/pkg/ops/scripts/import-client.py"
install -m 0644 "$source_dir/justfile" "$work/pkg/justfile"
chmod 0755 "$work/pkg/bin/gog"
tar -C "$work/pkg" -cf - . | tailscale ssh jeremie@browallia 'set -eu; umask 077; test "$(hostname)" = browallia; test "$(id -un)" = jeremie; test ! -e "$HOME/c/gogcli"; test ! -e "$HOME/.local/bin/just"; test ! -e /usr/local/bin/just; sudo -n true; mkdir -p "$HOME/c" "$HOME/.local/bin"; stage=$(mktemp -d "$HOME/c/.gogcli-install.XXXXXXXX"); trap '\''rm -rf "$stage"'\'' EXIT; tar -xf - -C "$stage"; test -x "$stage/bin/gog"; test -x "$stage/bin/just"; mkdir -p "$stage/runtime/pro"; chmod 700 "$stage/runtime" "$stage/runtime/pro"; mv "$stage" "$HOME/c/gogcli"; ln -s "$HOME/c/gogcli/bin/just" "$HOME/.local/bin/just"; sudo -n install -o root -g root -m 0755 "$HOME/c/gogcli/bin/just" /usr/local/bin/just; trap - EXIT; "$HOME/c/gogcli/bin/gog" --version; "$HOME/.local/bin/just" --version'

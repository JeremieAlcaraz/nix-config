#!/usr/bin/env bash
# Scénarios hors ligne de hosts/marigold/scripts/setup.sh : dépôts locaux, commandes système simulées.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export HOME="$T/home" LOG="$T/log" GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
unset NPM_CONFIG_PREFIX PI_CONFIG_REPO
mkdir -p "$HOME" "$T/bin" "$T/src"; : >"$LOG"
git config --global user.name t; git config --global user.email t@t; git config --global init.defaultBranch main
git config --global "url.$T/src/.insteadOf" "gitea@host.tailnet.example:jeremiealcaraz/"
stub() { printf '#!/bin/bash\n%s\n' "$2" >"$T/bin/$1"; chmod +x "$T/bin/$1"; }
stub uname 'echo Darwin'; stub id 'echo "${FAKE_USER:-jeremiealcaraz}"'; stub xcode-select 'exit 0'
stub brew 'exit 0'; stub nix 'exit 0'; stub op 'exit 0'; stub darwin-rebuild 'exit 0'
stub sudo 'echo "sudo $(basename "$1") ${*:2}" >>"$LOG"'
stub just 'echo "just $*" >>"$LOG"'
stub pi 'echo 9.9.9'
stub npm 'echo "npm $* [$(basename "$PWD")]" >>"$LOG"; [ "$1" != ci ] || mkdir -p node_modules'
stub bun 'echo "bun $* [$(basename "$PWD")]" >>"$LOG"; mkdir -p node_modules'
export PATH="$T/bin:$PATH"

repo() { git init -q "$T/src/$1.git"; (cd "$T/src/$1.git" && cat | bash -e && git add -A && git commit -qm init); }
repo agents <<'E2'
mkdir skills; echo x >skills/a
E2
repo pi-config <<'E2'
mkdir -p extensions/a extensions/b packages/c; echo x >justfile
for d in extensions/a packages/c; do echo '{"dependencies":{"x":"1"}}' >$d/package.json; done
echo '{}' >extensions/b/package.json
touch extensions/a/package-lock.json extensions/b/package-lock.json packages/c/bun.lock
E2
repo dotfiles <<'E2'
mkdir -p karabiner/.config/karabiner; echo '{"a": 1}' >karabiner/.config/karabiner/karabiner.json; echo x >justfile
cat >install <<'E3'
echo dotbot >>"$LOG"
[ -e "$HOME/.pi/agent/.git" ] || git clone -q gitea@host.tailnet.example:jeremiealcaraz/pi-config.git "$HOME/.pi/agent"
E3
E2
setup() { bash "$ROOT/hosts/marigold/scripts/setup.sh" "$@" >"$T/out" 2>&1; }
ok() { echo "ok - $1"; }; ko() { echo "FAIL - $1"; cat "$T/out" "$LOG"; exit 1; }

setup && [ ! -e "$HOME/c" ] && [ ! -s "$LOG" ] && ok "check ne modifie rien" || ko "check ne modifie rien"
! FAKE_USER=autre setup apply && [ ! -e "$HOME/c" ] && [ ! -s "$LOG" ] && ok "prérequis manquant : arrêt avant toute modification" || ko "prérequis"
setup apply || ko "installation neuve"
expected="sudo darwin-rebuild switch --flake $ROOT#marigold
just --justfile $HOME/c/dotfiles/justfile --working-directory $HOME/c/dotfiles env
dotbot
npm ci --omit=dev --ignore-scripts --legacy-peer-deps --no-audit --no-fund [a]
bun install --frozen-lockfile --production --ignore-scripts [c]
just --justfile $HOME/.pi/agent/justfile --working-directory $HOME/.pi/agent env"
[ "$(cat "$LOG")" = "$expected" ] && [ -e "$HOME/c/agents/.git" ] && ok "installation neuve, dans l'ordre" || ko "installation neuve, dans l'ordre"
: >"$LOG"; setup apply --skip-nix && ! grep -qE 'sudo|npm|bun' "$LOG" && ok "relance sans refaire, --skip-nix" || ko "relance"
mkdir -p "$HOME/.config/karabiner"; echo '{"a":1}' >"$HOME/.config/karabiner/karabiner.json"
setup check && ok "karabiner identique accepté" || ko "karabiner identique"
echo '{"a":2}' >"$HOME/.config/karabiner/karabiner.json"; : >"$LOG"
! setup apply && [ ! -s "$LOG" ] && ok "karabiner différent : refus" || ko "karabiner différent"
! setup nimporte && ok "argument inconnu refusé" || ko "argument inconnu"
echo "marigold setup tests passed"

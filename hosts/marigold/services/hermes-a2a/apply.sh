#!/usr/bin/env bash
# #906 A2A convergence. Default: preview. `apply`: write configs/env with backups and install the relay.
# Never restarts a gateway; prints whether a restart is needed. Run inside the op-work tmux session.
set -euo pipefail
mode=${1:-dry-run}
[[ $mode == dry-run || $mode == apply ]] || { echo 'usage: apply.sh [dry-run|apply]' >&2; exit 2; }
[[ $(hostname -s) == marigold ]] || { echo 'Run from Marigold.' >&2; exit 1; }
here=$(cd -- "$(dirname -- "$0")" && pwd)
repo=$(cd -- "$here/../../../.." && pwd)
flag=''; envmode=''
[[ $mode == apply ]] && { flag=--apply; envmode=apply; }
settings="$here/settings.json"
account=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["account"])' "$settings")
ref=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["token_ref"])' "$settings")

echo '== Marigold: config.yaml'
PYTHONDONTWRITEBYTECODE=1 uv --no-config run --no-project --with 'ruamel.yaml==0.18.16' python "$here/configure.py" marigold $flag

echo '== Marigold: .env (A2A)'
op read --account "$account" "$ref" | python3 "$here/env-secret.py" $envmode

echo '== Marigold: codex-smoke plugin'
plugin_dst="$HOME/.hermes/plugins/codex-smoke"
if diff -qr -x __pycache__ "$here/codex-smoke" "$plugin_dst" >/dev/null 2>&1; then echo '  unchanged'
elif [[ $mode == apply ]]; then
  mkdir -p "$plugin_dst"; install -m 0644 "$here/codex-smoke/__init__.py" "$here/codex-smoke/plugin.yaml" "$plugin_dst/"; echo '  installed; restart needed'
else echo '  would install; restart needed'; fi

echo '== Marigold: relay launchd'
relay_dst="$HOME/.local/libexec/hermes-a2a-relay.py"
plist_dst="$HOME/Library/LaunchAgents/com.jeremie.hermes-a2a-relay.plist"
label=com.jeremie.hermes-a2a-relay
if cmp -s "$here/relay.py" "$relay_dst" && cmp -s "$here/$label.plist" "$plist_dst" && launchctl print "gui/$(id -u)/$label" >/dev/null 2>&1; then
  echo '  unchanged'
elif [[ $mode == apply ]]; then
  mkdir -p "$(dirname "$relay_dst")"; install -m 0755 "$here/relay.py" "$relay_dst"; install -m 0644 "$here/$label.plist" "$plist_dst"
  launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$plist_dst"; echo '  (re)loaded'
else echo '  would install and (re)load'; fi

echo '== Hyacinth: config.yaml'
COPYFILE_DISABLE=1 tar -cf - -C "$here" configure.py settings.json | ssh -o BatchMode=yes -o ConnectTimeout=8 root@hyacinth "set -eu; test \"\$(hostname -s)\" = hyacinth; umask 077; d=\$(mktemp -d); trap 'rm -rf \"\$d\"' EXIT; tar -xf - -C \"\$d\"; PYTHONDONTWRITEBYTECODE=1 /root/c/hermes-agent/venv/bin/python \"\$d/configure.py\" hyacinth $flag"

echo '== Hyacinth: .env (all declared 1Password keys)'
python3 "$repo/hosts/hyacinth/scripts/hermes-env-secrets.py" "$mode"

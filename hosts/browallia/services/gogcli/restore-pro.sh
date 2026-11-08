#!/usr/bin/env bash
set -euo pipefail
set +x
# Run inside the authorized persistent 1Password tmux session, after install.sh apply.
[[ -n "${TMUX:-}" ]] || { echo 'Run inside the persistent 1Password tmux session' >&2; exit 2; }
target=jeremie@browallia
# Refuse a partial/existing profile: after uncertainty inspect before any retry.
tailscale ssh "$target" 'set -eu; test "$(hostname)" = browallia; p="$HOME/c/gogcli/runtime/pro"; test -d "$p"; test ! -e "$p/keyring-password"; test ! -e "$p/data"; test -f "$HOME/c/gogcli/ops/scripts/import-recovery.py"; test -f "$HOME/c/gogcli/ops/scripts/import-client.py"'
op read 'op://Personal/browallia-gogcli-keyring-password/password' --account my.1password.eu | tailscale ssh "$target" 'umask 077; test "$(hostname)" = browallia; python3 -c '\''import os,sys; p=os.path.expanduser("~/code/gogcli/runtime/pro/keyring-password"); data=sys.stdin.buffer.read(); assert len(data)>=32; fd=os.open(p,os.O_CREAT|os.O_EXCL|os.O_WRONLY,0o600); os.write(fd,data); os.close(fd)'\'''
op document get browallia-gogcli-pro-recovery --account my.1password.eu --vault Personal | tailscale ssh "$target" 'python3 "$HOME/c/gogcli/ops/scripts/import-recovery.py"'
op document get browallia-gogcli-pro-oauth-client --account my.1password.eu --vault Personal | tailscale ssh "$target" 'python3 "$HOME/c/gogcli/ops/scripts/import-client.py"'
tailscale ssh "$target" 'cd "$HOME/c/gogcli" && just auth-check pro --json' | python3 -c 'import json,sys; a=json.load(sys.stdin)["accounts"]; assert any(x.get("email")=="you@example.com" and x.get("valid") for x in a); print("Professional authentication valid")'

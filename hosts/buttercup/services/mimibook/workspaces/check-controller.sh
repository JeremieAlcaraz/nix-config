#!/usr/bin/env bash
set -euo pipefail

INSTALL_ROOT=/opt/infra/mimibook/workspaces
CONFIG=/etc/mimibook/workspaces.json
UNIT=mimibook-workspace-controller.service
SOCKET=/run/mimibook-workspaces/controller.sock

id mimibook-git >/dev/null
getent group mimibook-workspaces >/dev/null
case " $(id -Gn mimibook-git) " in *" mimibook-workspaces "*) ;; *) exit 1 ;; esac
case " $(id -Gn mimibook) " in *" mimibook-workspaces "*) ;; *) exit 1 ;; esac
[[ "$(stat -c '%U:%G:%a' "$CONFIG")" == root:mimibook-workspaces:640 ]]
[[ "$(stat -c '%U:%G:%a' /srv/mimibook/git)" == mimibook-git:mimibook-workspaces:770 ]]
[[ "$(stat -c '%U:%G:%a' /srv/mimibook/workspaces)" == mimibook-git:mimibook-workspaces:770 ]]
[[ "$(stat -c '%U:%G:%a' /var/lib/mimibook-workspaces)" == mimibook-git:mimibook-workspaces:750 ]]
[[ -S "$SOCKET" ]]
[[ "$(stat -c '%U:%G:%a' "$SOCKET")" == mimibook-git:mimibook-workspaces:660 ]]
systemctl is-enabled --quiet "$UNIT"
systemctl is-active --quiet "$UNIT"
[[ "$(systemctl show -p User --value "$UNIT")" == mimibook-git ]]
[[ "$(systemctl show -p Group --value "$UNIT")" == mimibook-workspaces ]]
systemctl cat "$UNIT" | grep -Fq 'ProtectSystem=strict'
systemctl cat "$UNIT" | grep -Fq 'NoNewPrivileges=true'
systemctl cat "$UNIT" | grep -Fq 'ReadWritePaths=/run/mimibook-workspaces /srv/mimibook/git /srv/mimibook/workspaces /var/lib/mimibook-workspaces'
[[ ! -e /srv/mimibook/repo/.git ]]
runuser -u mimibook -- python3 "$INSTALL_ROOT/controller.py" --config "$CONFIG" request --json '{"operation":"health"}' \
  | python3 -c 'import json,sys; p=json.load(sys.stdin); assert p["ok"] and p["data"]["status"] == "ok"'

if [[ -e /etc/mimibook/workspace-gitea.env ]]; then
  [[ "$(stat -c '%U:%G:%a' /etc/mimibook/workspace-gitea.env)" == root:root:600 ]]
  if runuser -u mimibook -- test -r /etc/mimibook/workspace-gitea.env; then
    echo "workspace credential is readable by the application user" >&2
    exit 1
  fi
fi
curl -fsS --max-time 10 http://127.0.0.1:8765/__chat-capabilities \
  | python3 -c 'import json,sys; p=json.load(sys.stdin); assert p["chat"] is True; assert any(x["id"]=="pi-coding-agent" for x in p["providers"])'
printf 'Mimibook workspace controller check passed; certified chat is enabled\n'

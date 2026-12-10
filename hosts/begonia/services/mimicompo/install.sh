#!/usr/bin/env bash
# Run on Begonia as root, from this folder. Idempotent.
# - soft-ui-lab.service serves /srv/soft-ui-lab/current on loopback 5173
#   (svc:mimicompo publishes it), replacing the archived MimiCompo runtime.
# - soft-ui-lab-sync.timer pulls build/private with a read-only deploy key.
#   The key is created here on first run and never leaves Begonia; its public
#   half is printed and must be added as a read-only deploy key on
#   jeremiealcaraz/soft-ui-lab (Gitea).
set -euo pipefail
[[ $(hostname -s) == begonia && $(id -u) == 0 ]]
id soft-ui-lab-sync >/dev/null 2>&1 || useradd --system --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin soft-ui-lab-sync
install -d -m 0755 -o soft-ui-lab-sync -g soft-ui-lab-sync /srv/soft-ui-lab /srv/soft-ui-lab/releases
chown -R soft-ui-lab-sync:soft-ui-lab-sync /srv/soft-ui-lab
install -d -m 0750 -o root -g soft-ui-lab-sync /etc/soft-ui-lab-sync
# Earlier location, unreachable by the service user (/etc/infra is 0700).
if [[ -f /etc/infra/soft-ui-lab/git.key && ! -f /etc/soft-ui-lab-sync/git.key ]]; then mv /etc/infra/soft-ui-lab/git.key /etc/infra/soft-ui-lab/git.key.pub /etc/soft-ui-lab-sync/; rm -rf /etc/infra/soft-ui-lab; fi
key=/etc/soft-ui-lab-sync/git.key
if [[ ! -f $key ]]; then
  ssh-keygen -q -t ed25519 -N '' -C 'begonia soft-ui-lab read-only deploy key' -f "$key"
fi
chown soft-ui-lab-sync:soft-ui-lab-sync "$key"; chmod 0600 "$key"
# Reuse the Gitea host key already pinned for the Begonia workspace.
install -m 0644 /etc/infra/workspaces/mimicompo/known_hosts /etc/soft-ui-lab-sync/known_hosts
chmod 0644 /etc/soft-ui-lab-sync/known_hosts
install -d -m 0755 /opt/infra/soft-ui-lab
install -m 0755 serve.py sync.sh /opt/infra/soft-ui-lab/
install -m 0644 soft-ui-lab.service soft-ui-lab-sync.service soft-ui-lab-sync.timer /etc/systemd/system/
systemctl daemon-reload
if systemctl is-enabled --quiet mimicompo.service 2>/dev/null || systemctl is-active --quiet mimicompo.service; then
  systemctl disable --now mimicompo.service
fi
systemctl enable soft-ui-lab.service soft-ui-lab-sync.timer
systemctl restart soft-ui-lab.service
systemctl start soft-ui-lab-sync.timer
echo "Deploy key (read-only on jeremiealcaraz/soft-ui-lab): $(cat "$key.pub")"

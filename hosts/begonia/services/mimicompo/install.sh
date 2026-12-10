#!/usr/bin/env bash
# Run on Begonia as root, from this folder. Idempotent.
# - mimicompo.service serves /srv/mimicompo/current on loopback 5173
#   (svc:mimicompo publishes it).
# - mimicompo-sync.timer pulls build/private of jeremiealcaraz/mimicompo with
#   a read-only deploy key. The key is created here on first run and never
#   leaves Begonia; its public half is printed and must be registered as a
#   read-only deploy key on that repository (Gitea).
# - Migrates the earlier soft-ui-lab names (units, user, paths, key) in place.
set -euo pipefail
[[ $(hostname -s) == begonia && $(id -u) == 0 ]]

# --- migration from the soft-ui-lab names (2026-12-10) ---
if [[ -f /etc/systemd/system/soft-ui-lab.service ]]; then
  systemctl disable --now soft-ui-lab-sync.timer 2>/dev/null || true
  [[ -d /srv/soft-ui-lab && ! -e /srv/mimicompo ]] && cp -a /srv/soft-ui-lab /srv/mimicompo
  [[ -d /etc/soft-ui-lab-sync && ! -e /etc/mimicompo-sync ]] && cp -a /etc/soft-ui-lab-sync /etc/mimicompo-sync
  migrate_service=1
fi

id mimicompo-sync >/dev/null 2>&1 || useradd --system --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin mimicompo-sync
install -d -m 0755 -o mimicompo-sync -g mimicompo-sync /srv/mimicompo /srv/mimicompo/releases
chown -R mimicompo-sync:mimicompo-sync /srv/mimicompo
install -d -m 0750 -o root -g mimicompo-sync /etc/mimicompo-sync
chgrp mimicompo-sync /etc/mimicompo-sync
key=/etc/mimicompo-sync/git.key
if [[ ! -f $key ]]; then
  ssh-keygen -q -t ed25519 -N '' -C 'begonia mimicompo read-only deploy key' -f "$key"
fi
chown mimicompo-sync:mimicompo-sync "$key"; chmod 0600 "$key"
# Reuse the Gitea host key already pinned for the Begonia workspace.
install -m 0644 /etc/infra/workspaces/mimicompo/known_hosts /etc/mimicompo-sync/known_hosts
install -d -m 0755 /opt/infra/mimicompo
install -m 0755 serve.py sync.sh /opt/infra/mimicompo/
install -m 0644 mimicompo.service mimicompo-sync.service mimicompo-sync.timer /etc/systemd/system/
systemctl daemon-reload

if [[ ${migrate_service:-0} == 1 ]]; then
  # Hand the loopback port over: stop the old unit, start the new one at once.
  systemctl disable --now soft-ui-lab.service
  systemctl enable --now mimicompo.service
  rm -f /etc/systemd/system/soft-ui-lab.service /etc/systemd/system/soft-ui-lab-sync.service /etc/systemd/system/soft-ui-lab-sync.timer
  systemctl daemon-reload; systemctl reset-failed 2>/dev/null || true
  rm -rf /srv/soft-ui-lab /etc/soft-ui-lab-sync /opt/infra/soft-ui-lab /var/cache/soft-ui-lab-sync
  id soft-ui-lab-sync >/dev/null 2>&1 && userdel soft-ui-lab-sync
fi
systemctl enable mimicompo.service mimicompo-sync.timer
systemctl is-active --quiet mimicompo.service || systemctl start mimicompo.service
systemctl start mimicompo-sync.timer
echo "Deploy key (read-only on jeremiealcaraz/mimicompo): $(cat "$key.pub")"

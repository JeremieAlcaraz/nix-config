#!/usr/bin/env bash
# Run on Begonia as root, from this folder, after a first release
# (soft-ui-lab: scripts/deploy-private.sh). Takes over loopback port 5173 from
# the archived MimiCompo runtime, so svc:mimicompo keeps its URL. MimiCompo's
# unit, checkout and data stay in place; its unit is only stopped and disabled.
set -euo pipefail
[[ $(hostname -s) == begonia && $(id -u) == 0 ]]
[[ -f /srv/soft-ui-lab/current/index.html ]] || { echo 'No release yet: run scripts/deploy-private.sh from soft-ui-lab first' >&2; exit 1; }
install -d -m 0755 /opt/infra/soft-ui-lab
install -m 0755 serve.py /opt/infra/soft-ui-lab/serve.py
install -m 0644 soft-ui-lab.service /etc/systemd/system/soft-ui-lab.service
systemctl daemon-reload
if systemctl is-enabled --quiet mimicompo.service 2>/dev/null || systemctl is-active --quiet mimicompo.service; then
  systemctl disable --now mimicompo.service
  echo 'MimiCompo runtime stopped and disabled (data kept in /var/lib/mimicompo).'
fi
systemctl enable soft-ui-lab.service
systemctl restart soft-ui-lab.service
sleep 1
bash ./check.sh

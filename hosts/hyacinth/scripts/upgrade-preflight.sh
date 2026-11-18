#!/usr/bin/env bash
# Read-only observations for #842. No package install, config write or restart.
set -euo pipefail
if [[ "$#" -eq 1 && "$1" == --fixture-journal ]]; then
  ssh -o BatchMode=yes -o ConnectTimeout=10 crocus 'pct exec 113 -- journalctl --since "-10min" -u "hermes-upgrade-842-fixture-*" --no-pager -n 35'
  exit 0
fi
if [[ "${1:-}" != "--inspect" || "$#" -ne 1 ]]; then
  echo 'Usage: bash hosts/hyacinth/scripts/upgrade-preflight.sh --inspect'
  echo 'Reads CT113 service, dependency/source identity and backup snapshot metadata.'
  exit 2
fi
ssh -o BatchMode=yes -o ConnectTimeout=10 crocus 'pct exec 113 -- bash -s' <<'REMOTE'
set -euo pipefail
printf '\n== gateway ==\n'
systemctl show hermes-gateway.service -p ActiveState -p MainPID -p ActiveEnterTimestamp
printf '\n== backup timer/service ==\n'
systemctl show hermes-runtime-restic-backup.service -p Result -p ExecMainStatus
systemctl list-timers hermes-runtime-restic-backup.timer --no-pager
printf '\n== source/runtime metadata (no secrets) ==\n'
/root/c/hermes-agent/venv/bin/python - <<'PY'
import hashlib
import json
import platform
from pathlib import Path
import tomllib
import importlib.metadata
import yaml
source = Path('/root/c/hermes-agent')
home = Path('/root/.local/state/hermes-runtime')
project = tomllib.loads((source / 'pyproject.toml').read_text())['project']
config = yaml.safe_load((home / 'config.yaml').read_text()) or {}
approvals = config.get('approvals') or {}
delegation = config.get('delegation') or {}
security = {key: approvals.get(key) if approvals.get(key) in ('manual', 'smart', 'off', 'deny', 'approve') else 'unset'
            for key in ('mode', 'cron_mode', 'single_query_mode', 'unattended_mode')}
limits = {key: delegation.get(key) if type(delegation.get(key)) is int else 'unset'
          for key in ('max_concurrent_children', 'max_iterations')}
env_lines = (home / '.env').read_text().splitlines()
yolo = any(line.strip() in ('HERMES_YOLO_MODE=1', 'HERMES_YOLO_MODE=true') for line in env_lines)
print(json.dumps({
    'python': platform.python_version(),
    'source_version': project['version'],
    'package_version': importlib.metadata.version('hermes-agent'),
    'source_hashes': {name: hashlib.sha256((source / name).read_bytes()).hexdigest()
                      for name in ('hermes_cli/main.py', 'pyproject.toml')},
    'databases': sorted(p.name for p in home.glob('*.db')),
    'effective_skills': str((home / 'skills').resolve()),
    'approval_policy': security,
    'delegation_limits': limits,
    'runtime_env_yolo_enabled': yolo,
}, sort_keys=True))
PY
printf '\n== rehearsal cleanup (must be empty) ==\n'
find /var/tmp -maxdepth 1 -type d \( -name 'hermes-upgrade-rehearsal.*' -o -name 'hyacinth-upgrade-export.*' \) -print
systemctl list-units --all 'hermes-upgrade-rehearsal-*' --no-legend --no-pager

printf '\n== live skills checkout ==\n'
git -C /root/c/hermes-config status --short --branch
printf '\n== backup snapshot metadata ==\n'
ENV_FILE=/etc/hyacinth/hermes-runtime-restic-backup.env
[[ -r "$ENV_FILE" ]] || { echo 'Missing backup environment'; exit 1; }
# shellcheck disable=SC1090
source "$ENV_FILE"
[[ "$RESTIC_REPOSITORY" == 'rclone:gdrive_crocus:hyacinth-hermes-runtime' ]] || {
  echo 'Unexpected backup repository'; exit 1;
}
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG XDG_CACHE_HOME
restic snapshots --no-lock --json --host hyacinth --tag hyacinth --tag hermes-gateway |
  python3 -c 'import json,sys; rows=json.load(sys.stdin); rows.sort(key=lambda x:x["time"]); print(json.dumps({"snapshot_count":len(rows),"latest": [{k:r.get(k) for k in ("id","short_id","time","hostname","tags")} for r in rows[-1:]]}))'
REMOTE

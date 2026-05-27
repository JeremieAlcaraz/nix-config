#!/usr/bin/env bash
set -euo pipefail

PROXMOX_NODE="${CROCUS_PROXMOX_NODE:-crocus}"
HOSTS_ROOT="${CROCUS_LXC_HOSTS_ROOT:-hosts}"
RUN_HOST_CHECKS=0

usage() {
  cat <<'EOF'
Usage: ops/proxmox/check-crocus-lxc.sh [--host-checks]

Read-only global validation for declared crocus LXC hosts.

Default checks:
  - inventories under hosts/<flower>/inventory.yaml are parseable enough for CT metadata;
  - each declared crocus CT exists in `pct list`;
  - runtime status matches inventory status;
  - Proxmox CT name is either the target flower name or a declared legacy name;
  - running CTs report their OS hostname;
  - running CTs with expected/current Tailscale metadata can run `tailscale status --self`.

Optional:
  --host-checks  run each declared hosts/<flower>/scripts/check.sh when present.
                 This remains non-rename/non-reset, but it may perform deeper service checks.

This script intentionally does not rename CTs and does not run Tailscale reset/auth commands.
EOF
}

while (($#)); do
  case "$1" in
    --host-checks) RUN_HOST_CHECKS=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

command -v python3 >/dev/null || { echo "python3 is required" >&2; exit 2; }
command -v ssh >/dev/null || { echo "ssh is required" >&2; exit 2; }

TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT

PCT_LIST="$TMP_DIR/pct-list.txt"
INVENTORY_TSV="$TMP_DIR/inventory.tsv"

printf '[crocus-lxc-check] fetching pct list from %s\n' "$PROXMOX_NODE"
ssh "$PROXMOX_NODE" pct list > "$PCT_LIST"

python3 - "$HOSTS_ROOT" > "$INVENTORY_TSV" <<'PY'
import pathlib, re, sys
root = pathlib.Path(sys.argv[1])
for path in sorted(root.glob('*/inventory.yaml')):
    text = path.read_text()
    if 'type: proxmox-lxc' not in text or 'proxmox_node: crocus' not in text:
        continue
    def scalar(key, default=''):
        m = re.search(rf'(?m)^\s*{re.escape(key)}:\s*(.+?)\s*$', text)
        return (m.group(1).strip().strip('"\'') if m else default)
    host = scalar('host', path.parent.name)
    status = scalar('status')
    ctid = scalar('ctid')
    expected = ''
    current = ''
    in_ts = False
    for line in text.splitlines():
        if re.match(r'^\s{2}tailscale:\s*$', line):
            in_ts = True
            continue
        if in_ts and re.match(r'^\S', line):
            in_ts = False
        if in_ts:
            m = re.match(r'^\s{4}expected_hostname:\s*(.+?)\s*$', line)
            if m: expected = m.group(1).strip().strip('"\'')
            m = re.match(r'^\s{4}current_hostname:\s*(.+?)\s*$', line)
            if m: current = m.group(1).strip().strip('"\'')
    legacy = []
    m = re.search(r'(?ms)^legacy_names:\s*\n((?:\s+-\s+.*\n)+)', text)
    if m:
        for item in re.findall(r'^\s+-\s+(.+?)\s*$', m.group(1), re.M):
            legacy.append(item.strip().strip('"\''))
    check_script = scalar('script')
    if not check_script:
        candidate = path.parent / 'scripts' / 'check.sh'
        check_script = str(candidate) if candidate.exists() else ''
    fields = [host, ctid, status, expected, current, ','.join(legacy), check_script, str(path)]
    print('\t'.join(fields))
PY

python3 - "$PCT_LIST" "$INVENTORY_TSV" <<'PY'
import sys
pct_path, inv_path = sys.argv[1:3]
pct = {}
for line in open(pct_path):
    parts = line.split()
    if not parts or parts[0] == 'VMID':
        continue
    vmid, status = parts[0], parts[1]
    name = parts[-1]
    pct[vmid] = {'status': status, 'name': name}

rows = []
failures = []
warnings = []
for line in open(inv_path):
    host, ctid, expected_status, expected_ts, current_ts, legacy_csv, check_script, inv = line.rstrip('\n').split('\t')
    legacy = [x for x in legacy_csv.split(',') if x]
    allowed_names = {host, *legacy}
    actual = pct.get(ctid)
    result = 'OK'
    notes = []
    if not ctid:
        result = 'FAIL'; failures.append(f'{host}: missing ctid in {inv}')
    elif not actual:
        result = 'FAIL'; failures.append(f'{host}: CT {ctid} missing from pct list')
    else:
        if actual['status'] != expected_status:
            result = 'FAIL'; failures.append(f'{host}: CT {ctid} status {actual["status"]}, expected {expected_status}')
        if actual['name'] not in allowed_names:
            result = 'FAIL'; failures.append(f'{host}: CT {ctid} Proxmox name {actual["name"]!r} not in allowed names {sorted(allowed_names)}')
        if expected_ts and current_ts and expected_ts != current_ts and actual['status'] == 'running':
            notes.append(f'rename pending tailscale {current_ts}->{expected_ts}')
        if actual['name'] != host:
            notes.append(f'rename pending pct {actual["name"]}->{host}')
    rows.append((result, host, ctid, expected_status, actual['status'] if actual else '-', actual['name'] if actual else '-', current_ts or '-', expected_ts or '-', '; '.join(notes)))

print('\nDeclared crocus LXC inventory:')
print('| Result | Host | CTID | Expected status | Actual status | Proxmox name | TS current | TS target | Notes |')
print('|---|---:|---:|---|---|---|---|---|---|')
for row in rows:
    print('| ' + ' | '.join(row) + ' |')

if failures:
    print('\nFailures:')
    for f in failures:
        print(f'- {f}')
    sys.exit(1)
if warnings:
    print('\nWarnings:')
    for w in warnings:
        print(f'- {w}')
PY

printf '\n[crocus-lxc-check] checking live read-only identities for running CTs\n'
while IFS=$'\t' read -r host ctid expected_status expected_ts current_ts legacy check_script inv; do
  [[ "$expected_status" == "running" ]] || { printf '[skip] %s CT%s is expected %s\n' "$host" "$ctid" "$expected_status"; continue; }
  printf '[check] %s CT%s hostname\n' "$host" "$ctid"
  ssh "$PROXMOX_NODE" "pct exec '$ctid' -- hostname" </dev/null >/dev/null
  if [[ -n "$expected_ts" || -n "$current_ts" ]]; then
    printf '[check] %s CT%s tailscale self\n' "$host" "$ctid"
    ssh "$PROXMOX_NODE" "pct exec '$ctid' -- sh -lc 'tailscale status --self >/dev/null'" </dev/null
  fi
  if [[ "$RUN_HOST_CHECKS" -eq 1 ]]; then
    if [[ -n "$check_script" && -x "$check_script" ]]; then
      printf '[deep] %s via %s\n' "$host" "$check_script"
      "$check_script"
    else
      printf '[deep-skip] %s has no executable check script\n' "$host"
    fi
  fi
done < "$INVENTORY_TSV"

printf '\n[crocus-lxc-check] OK\n'

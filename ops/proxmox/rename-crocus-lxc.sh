#!/usr/bin/env bash
set -euo pipefail

PROXMOX_NODE="${CROCUS_PROXMOX_NODE:-crocus}"
HOSTS_ROOT="${CROCUS_LXC_HOSTS_ROOT:-hosts}"
MODE="plan"
TARGET_HOST=""
CONFIRM=""

usage() {
  cat <<'EOF'
Usage:
  ops/proxmox/rename-crocus-lxc.sh [--plan]
  ops/proxmox/rename-crocus-lxc.sh --host <flower> [--dry-run]
  ops/proxmox/rename-crocus-lxc.sh --host <flower> --apply --confirm <old-name->new-name>

Safe crocus LXC rename flow.

Default / --plan:
  Print the fleet rename plan from hosts/<flower>/inventory.yaml and live pct state.

--host <flower> --dry-run:
  Print the exact per-host procedure, checks, rollback and Tailscale follow-up notes.

--host <flower> --apply --confirm <old-name->new-name>:
  Apply only Proxmox CT hostname and in-guest OS hostname for one CT.
  This mode refuses stopped CTs for OS hostname changes and never performs Tailscale
  reset, re-auth or mutation. Tailscale rename remains an explicit manual/API step
  after service checks pass.

Safety properties:
  - no batch apply;
  - no Tailscale reset/re-auth;
  - no Tailscale command is executed by this script;
  - expected source/target names must match inventory and live pct state;
  - run `just crocus-lxc-check` before and after.
EOF
}

log() { printf '[crocus-lxc-rename] %s\n' "$*"; }
fail() { printf '[crocus-lxc-rename] ERROR: %s\n' "$*" >&2; exit 1; }
quote() { printf '%q' "$1"; }

while (($#)); do
  case "$1" in
    --plan) MODE="plan" ;;
    --dry-run) MODE="dry-run" ;;
    --apply) MODE="apply" ;;
    --host)
      shift
      [[ $# -gt 0 ]] || fail "--host requires a value"
      TARGET_HOST="$1"
      ;;
    --confirm)
      shift
      [[ $# -gt 0 ]] || fail "--confirm requires a value"
      CONFIRM="$1"
      ;;
    -h|--help) usage; exit 0 ;;
    *) fail "unknown argument: $1" ;;
  esac
  shift
done

command -v python3 >/dev/null || fail "python3 is required"
command -v ssh >/dev/null || fail "ssh is required"

TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT
PCT_LIST="$TMP_DIR/pct-list.txt"
INVENTORY_JSONL="$TMP_DIR/inventory.jsonl"

ssh "$PROXMOX_NODE" pct list > "$PCT_LIST"

python3 - "$HOSTS_ROOT" > "$INVENTORY_JSONL" <<'PY'
import json, pathlib, re, sys
root = pathlib.Path(sys.argv[1])
for path in sorted(root.glob('*/inventory.yaml')):
    text = path.read_text()
    if 'type: proxmox-lxc' not in text or 'proxmox_node: crocus' not in text:
        continue
    def scalar(key, default=''):
        m = re.search(rf'(?m)^\s*{re.escape(key)}:\s*(.+?)\s*$', text)
        return (m.group(1).strip().strip('"\'') if m else default)
    legacy = []
    m = re.search(r'(?ms)^legacy_names:\s*\n((?:\s+-\s+.*\n)+)', text)
    if m:
        legacy = [x.strip().strip('"\'') for x in re.findall(r'^\s+-\s+(.+?)\s*$', m.group(1), re.M)]
    expected_ts = ''
    current_ts = ''
    in_ts = False
    for line in text.splitlines():
        if re.match(r'^\s{2}tailscale:\s*$', line):
            in_ts = True
            continue
        if in_ts and re.match(r'^\S', line):
            in_ts = False
        if in_ts:
            m = re.match(r'^\s{4}expected_hostname:\s*(.+?)\s*$', line)
            if m: expected_ts = m.group(1).strip().strip('"\'')
            m = re.match(r'^\s{4}current_hostname:\s*(.+?)\s*$', line)
            if m: current_ts = m.group(1).strip().strip('"\'')
    print(json.dumps({
        'host': scalar('host', path.parent.name),
        'ctid': scalar('ctid'),
        'status': scalar('status'),
        'legacy_names': legacy,
        'expected_tailscale': expected_ts,
        'current_tailscale': current_ts,
        'inventory': str(path),
    }, ensure_ascii=False))
PY

python3 - "$PCT_LIST" "$INVENTORY_JSONL" "$TARGET_HOST" > "$TMP_DIR/selected.json" <<'PY'
import json, sys
pct_path, inv_path, target = sys.argv[1:]
pct = {}
for line in open(pct_path):
    parts = line.split()
    if parts and parts[0] != 'VMID':
        pct[parts[0]] = {'status': parts[1], 'name': parts[-1]}
rows = []
for line in open(inv_path):
    row = json.loads(line)
    live = pct.get(row['ctid'])
    row['live_status'] = live['status'] if live else ''
    row['live_name'] = live['name'] if live else ''
    for key in ('expected_tailscale', 'current_tailscale'):
        if row.get(key) in ('null', 'None', '~'):
            row[key] = ''
    row['rename_needed'] = bool(live and live['name'] != row['host'])
    row['tailscale_rename_needed'] = bool(row.get('current_tailscale') and row.get('expected_tailscale') and row['current_tailscale'] != row['expected_tailscale'])
    rows.append(row)
if target:
    rows = [r for r in rows if r['host'] == target]
    if not rows:
        raise SystemExit(f'unknown declared crocus LXC host: {target}')
print(json.dumps(rows, ensure_ascii=False, indent=2))
PY

print_plan() {
  python3 - "$TMP_DIR/selected.json" <<'PY'
import json, sys
rows = json.load(open(sys.argv[1]))
print('| Host | CTID | Live status | Live Proxmox name | Target name | Tailscale current | Tailscale target | Action |')
print('|---|---:|---|---|---|---|---|---|')
for r in rows:
    actions=[]
    if r['rename_needed']: actions.append('rename pct/os')
    if r['tailscale_rename_needed']: actions.append('rename tailscale manually')
    if not actions: actions.append('none')
    print(f"| {r['host']} | {r['ctid']} | {r['live_status'] or '-'} | {r['live_name'] or '-'} | {r['host']} | {r.get('current_tailscale') or '-'} | {r.get('expected_tailscale') or '-'} | {', '.join(actions)} |")
PY
}

print_host_procedure() {
  python3 - "$TMP_DIR/selected.json" <<'PY'
import json, sys
rows = json.load(open(sys.argv[1]))
if len(rows) != 1:
    raise SystemExit('host procedure requires exactly one host')
r=rows[0]
old=r['live_name']; new=r['host']; ctid=r['ctid']; ts_old=r.get('current_tailscale') or old; ts_new=r.get('expected_tailscale') or new
print(f"# Rename dry-run for {new} / CT{ctid}\n")
print('## Preconditions')
print('```bash')
print('just crocus-lxc-check')
print(f"ssh crocus 'pct status {ctid}; pct config {ctid} | grep -E \"^(hostname|net0):\"'")
print('```\n')
print('## Snapshot / rollback anchor')
print('```bash')
print(f"ssh crocus 'pct snapshot {ctid} pre-rename-{new}-$(date +%Y%m%d-%H%M%S) --description " + '"before flower rename"' + "'")
print('```\n')
print('## Apply Proxmox + OS hostname only')
print('```bash')
print(f"./ops/proxmox/rename-crocus-lxc.sh --host {new} --apply --confirm '{old}->{new}'")
print('```\n')
print('Equivalent manual commands:')
print('```bash')
print(f"ssh crocus 'pct set {ctid} --hostname {new}'")
if r['live_status'] == 'running':
    print(f"ssh crocus 'pct exec {ctid} -- hostnamectl set-hostname {new}'")
    print(f"ssh crocus 'pct exec {ctid} -- sh -lc \"hostname; hostnamectl --static\"'")
else:
    print(f"# CT{ctid} is stopped; start it before changing/verifying OS hostname.")
print('```\n')
print('## Tailscale follow-up')
print('This script deliberately does not mutate Tailscale. After Proxmox/OS checks pass, rename the Tailscale node explicitly through the admin UI/API/approved workflow:')
print(f"- current: `{ts_old}`")
print(f"- target: `{ts_new}`")
print('\nDo not run reset/re-auth. For poppy, never run direct Tailscale commands without explicit approval.\n')
print('## Post-checks')
print('```bash')
print('just crocus-lxc-check')
print(f"ssh crocus 'pct list | grep -E \"^ *{ctid} +\"'")
if r['live_status'] == 'running':
    print(f"ssh crocus 'pct exec {ctid} -- hostname'")
    print(f"ssh crocus 'pct exec {ctid} -- tailscale status --self'")
    print(f"just {new}-check  # if available")
print('```\n')
print('## Rollback')
print('```bash')
print(f"ssh crocus 'pct set {ctid} --hostname {old}'")
if r['live_status'] == 'running':
    print(f"ssh crocus 'pct exec {ctid} -- hostnamectl set-hostname {old}'")
print('# Restore Tailscale node name manually if it was changed.')
print('just crocus-lxc-check')
print('```')
PY
}

apply_host() {
  local row host ctid old status expected_confirm
  row="$(cat "$TMP_DIR/selected.json")"
  host="$(python3 -c 'import json,sys; print(json.load(sys.stdin)[0]["host"])' <<<"$row")"
  ctid="$(python3 -c 'import json,sys; print(json.load(sys.stdin)[0]["ctid"])' <<<"$row")"
  old="$(python3 -c 'import json,sys; print(json.load(sys.stdin)[0]["live_name"])' <<<"$row")"
  status="$(python3 -c 'import json,sys; print(json.load(sys.stdin)[0]["live_status"])' <<<"$row")"
  expected_confirm="${old}->${host}"

  [[ -n "$TARGET_HOST" ]] || fail "--apply requires --host"
  [[ "$CONFIRM" == "$expected_confirm" ]] || fail "confirmation mismatch; expected --confirm '$expected_confirm'"
  [[ -n "$ctid" && -n "$old" ]] || fail "missing live CT data"
  [[ "$old" != "$host" ]] || fail "CT already has target Proxmox name: $host"
  [[ "$status" == "running" ]] || fail "refusing apply on non-running CT $ctid; start it and retry, or perform manual Proxmox-only rename"

  log "pre-checking global baseline"
  ./ops/proxmox/check-crocus-lxc.sh >/dev/null

  log "applying Proxmox CT hostname: $old -> $host"
  ssh "$PROXMOX_NODE" "pct set $(quote "$ctid") --hostname $(quote "$host")"

  log "applying in-guest OS hostname: $old -> $host"
  ssh "$PROXMOX_NODE" "pct exec $(quote "$ctid") -- hostnamectl set-hostname $(quote "$host")"

  log "post-checking hostname"
  ssh "$PROXMOX_NODE" "pct exec $(quote "$ctid") -- sh -lc 'test \"\$(hostname)\" = $(quote "$host") && test \"\$(hostnamectl --static)\" = $(quote "$host")'"

  log "Tailscale was not changed by this script; perform approved Tailscale node rename separately if needed"
  log "run: just crocus-lxc-check"
}

case "$MODE" in
  plan)
    print_plan
    ;;
  dry-run)
    [[ -n "$TARGET_HOST" ]] || fail "--dry-run requires --host <flower>"
    print_host_procedure
    ;;
  apply)
    apply_host
    ;;
  *) fail "unknown mode: $MODE" ;;
esac

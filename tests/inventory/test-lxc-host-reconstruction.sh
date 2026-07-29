#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PROVISION="$ROOT/ops/proxmox/lxc-app-host/provision-host.sh"
RUNTIME_FILE="$ROOT/ops/proxmox/lxc-app-host/runtime-file.sh"
RESTIC_SETUP="$ROOT/ops/proxmox/lxc-app-host/restic-setup.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/provider"
log="$tmp/calls.log"
: >"$log"

cat >"$tmp/bin/ssh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'ssh %s\n' "$*" >>"$FAKE_LOG"
last=""
for arg in "$@"; do last="$arg"; done
case "$last" in
  *'/cluster/resources'*)
    if [[ "${FAKE_SCENARIO:-existing}" == absent ]]; then
      echo '[]'
    else
      if [[ "${FAKE_EXPECTED_STATE:-running}" == stopped ]]; then
        echo '[{"vmid":126,"node":"daisy","name":"gardenia"}]'
      else
        echo '[{"vmid":121,"node":"daisy","name":"violet"}]'
      fi
    fi
    ;;
  *'/lxc/121/config'*)
    echo '{"hostname":"violet","ostype":"debian","arch":"amd64","unprivileged":1,"rootfs":"local-zfs:subvol-121-disk-0,size=16G","net0":"name=eth0,bridge=vmbr0,hwaddr=AA:BB:CC:DD:EE:FF,ip=dhcp,type=veth","cores":1,"memory":1024,"swap":512,"features":"nesting=1","onboot":1,"protection":0,"tags":"violet;memos;daisy;app","lxc":[["lxc.cgroup2.devices.allow","c 10:200 rwm"],["lxc.mount.entry","/dev/net/tun dev/net/tun none bind,create=file"]]}'
    ;;
  *'/lxc/126/config'*)
    echo '{"hostname":"gardenia","ostype":"debian","arch":"amd64","unprivileged":1,"rootfs":"local-zfs:subvol-126-disk-0,size=32G","net0":"name=eth0,bridge=vmbr0,hwaddr=AA:BB:CC:DD:EE:FF,ip=dhcp,type=veth","cores":2,"memory":4096,"swap":1024,"features":"nesting=1","onboot":0,"protection":0,"tags":"app;daisy;gardenia;twenty","lxc":[["lxc.cgroup2.devices.allow","c 10:200 rwm"],["lxc.mount.entry","/dev/net/tun dev/net/tun none bind,create=file"]]}'
    ;;
  *'pveam list'*) echo 'local:vztmpl/debian-12-standard_12.12-1_amd64.tar.zst' ;;
  *'pct status'*) echo "${FAKE_EXPECTED_STATE:-running}" ;;
  *'bash -s'*) cat >/dev/null ;;
  *'test -s '* ) [[ "${FAKE_RUNTIME_EXISTS:-0}" == 1 ]] ;;
  *) true ;;
esac
EOF

cat >"$tmp/bin/tailscale" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'tailscale %s\n' "$*" >>"$FAKE_LOG"
if [[ "${3:-}" == 'test -s '* ]]; then
  [[ "${FAKE_RUNTIME_EXISTS:-0}" == 1 ]]
  exit
fi
if [[ "${3:-}" == 'tailscale status --self --json' ]]; then
  printf '{"Self":{"HostName":"violet","DNSName":"host.tailnet.example."}}\n'
  exit
fi
if [[ "$*" == *'set -euo pipefail'* ]]; then
  cat >/dev/null
fi
EOF

cat >"$tmp/bin/just" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'just %s create=%s ctid=%s rootfs=%s node=%s\n' "$*" "${CREATE_MODE:-}" "${CTID:-}" "${ROOTFS:-}" "${PROXMOX_NODE:-}" >>"$FAKE_LOG"
if [[ "$*" == *ai-up* ]]; then
  printf 'Formatting subvol...\nCreating filesystem with 4194304 blocks...\n'
  printf '{"ctid":121,"name":"violet","node":"daisy","tailscale_ip":"192.0.2.20"}\n'
fi
EOF
chmod +x "$tmp/bin/ssh" "$tmp/bin/tailscale" "$tmp/bin/just"

# Every host dry-run must be completely offline, including app and backup plans.
for host in violet zinnia dahlia peony cosmos azalea lily primrose tulip lotus freesia gardenia; do
  PATH="$tmp/bin:$PATH" FAKE_LOG="$log" "$ROOT/hosts/$host/scripts/provision.sh" dry-run >/dev/null
  PATH="$tmp/bin:$PATH" FAKE_LOG="$log" "$ROOT/hosts/$host/scripts/apply.sh" dry-run >/dev/null
done
[[ ! -s "$log" ]] || { echo "dry-run unexpectedly called a remote command" >&2; cat "$log" >&2; exit 1; }

# Existing CT: read-only check first, then converge only mutable settings.
PATH="$tmp/bin:$PATH" FAKE_LOG="$log" LXC_PROVIDER_DIR="$tmp/provider" \
  "$PROVISION" --host violet check >/dev/null
if grep -q 'pct set' "$log"; then
  echo "read-only provisioning check attempted convergence" >&2
  exit 1
fi
: >"$log"
PATH="$tmp/bin:$PATH" FAKE_LOG="$log" FAKE_EXPECTED_STATE=stopped LXC_PROVIDER_DIR="$tmp/provider" \
  "$PROVISION" --host gardenia check >/dev/null
if grep -q '^tailscale ' "$log"; then
  echo "stopped-host provisioning check unexpectedly contacted Tailscale" >&2
  exit 1
fi
: >"$log"
PATH="$tmp/bin:$PATH" FAKE_LOG="$log" LXC_PROVIDER_DIR="$tmp/provider" \
  "$PROVISION" --host violet apply >/dev/null
grep -q 'pct set.*--cores.*--onboot.*--protection' "$log"
if grep -q 'just ai-up' "$log"; then
  echo "existing CT unexpectedly invoked provider creation" >&2
  exit 1
fi
: >"$log"

# Missing CT: require an auth-key file and call pve-ct-provider in OS-template mode.
if PATH="$tmp/bin:$PATH" FAKE_LOG="$log" FAKE_SCENARIO=absent LXC_PROVIDER_DIR="$tmp/provider" \
  "$PROVISION" --host violet apply >/dev/null 2>&1; then
  echo "absent CT unexpectedly provisioned without a Tailscale auth-key file" >&2
  exit 1
fi
authkey="$tmp/tailscale-authkey"
printf 'fixture-auth-key\n' >"$authkey"
: >"$log"
PATH="$tmp/bin:$PATH" FAKE_LOG="$log" FAKE_SCENARIO=absent LXC_PROVIDER_DIR="$tmp/provider" \
  LXC_TAILSCALE_AUTHKEY_FILE="$authkey" "$PROVISION" --host violet apply >/dev/null
grep -q 'just ai-up create=ostemplate ctid=121 rootfs=local-zfs:16 node=daisy' "$log"

# Runtime files preserve an existing destination and atomically stream a missing one.
: >"$log"
PATH="$tmp/bin:$PATH" FAKE_LOG="$log" FAKE_RUNTIME_EXISTS=1 \
  "$RUNTIME_FILE" --host violet --destination /opt/daisy-apps/memos/.env apply >/dev/null
grep -q 'tailscale ssh root@violet test -s' "$log"
source_file="$tmp/runtime.env"
printf 'EXAMPLE=value\n' >"$source_file"
: >"$log"
PATH="$tmp/bin:$PATH" FAKE_LOG="$log" FAKE_RUNTIME_EXISTS=0 RUNTIME_FILE_SOURCE="$source_file" \
  "$RUNTIME_FILE" --host violet --destination /opt/daisy-apps/memos/.env apply >/dev/null
grep -q 'tailscale ssh root@violet set -euo pipefail' "$log"

# Restic dry-run resolves machine-readable config without remote access.
: >"$log"
PATH="$tmp/bin:$PATH" FAKE_LOG="$log" "$RESTIC_SETUP" --host violet --workload memos dry-run >/dev/null
[[ ! -s "$log" ]] || { echo "Restic dry-run unexpectedly opened a remote connection" >&2; exit 1; }

# Apply wiring must install the password, pinned rclone config and timer with the declared values.
cat >"$tmp/bin/fake-helper" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'helper %s\n' "$*" >>"$FAKE_LOG"
EOF
chmod +x "$tmp/bin/fake-helper"
: >"$log"
PATH="$tmp/bin:$PATH" FAKE_LOG="$log" \
  LXC_RUNTIME_FILE_HELPER="$tmp/bin/fake-helper" \
  LXC_RCLONE_ROLLOUT_HELPER="$tmp/bin/fake-helper" \
  LXC_RESTIC_INSTALL_HELPER="$tmp/bin/fake-helper" \
  "$RESTIC_SETUP" --host violet --workload memos apply >/dev/null
grep -q 'helper --host violet --destination /root/.config/restic/password --mode 0600 apply' "$log"
grep -q 'helper violet apply' "$log"
grep -q 'helper memos violet /opt/daisy-apps/memos/data rclone:gdrive_capsule:memos \*-\*-\* 02:00:00 apply' "$log"

printf 'LXC reconstruction tests: offline plans, existing convergence, absent creation, secret handoff and backup wiring passed\n'

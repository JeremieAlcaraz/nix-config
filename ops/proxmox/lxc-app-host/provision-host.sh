#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: provision-host.sh --host NAME [dry-run|check|apply]

Converge the Proxmox boundary declared by a first-class LXC inventory.
Dry-run is repository-only, check is remote read-only, and apply may create or modify the named CT and therefore
must be invoked explicitly after reviewing the plan.
EOF
}

HOST=""
MODE="dry-run"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --host) HOST="${2:?missing host}"; shift 2 ;;
    dry-run|check|apply) MODE="$1"; shift ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

[[ "$HOST" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "invalid host: ${HOST:-<empty>}" >&2; exit 2; }

ROOT="${INFRA_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
INVENTORY="$ROOT/hosts/$HOST/inventory.yaml"
PROVIDER_DIR="${LXC_PROVIDER_DIR:-$HOME/c/pve-ct-provider}"
WAIT_TS_TIMEOUT="${LXC_WAIT_TS_TIMEOUT:-240}"
TAILSCALE_AUTHKEY_FILE="${LXC_TAILSCALE_AUTHKEY_FILE:-}"

for command in yq jq; do
  command -v "$command" >/dev/null 2>&1 || { echo "$command is required" >&2; exit 1; }
done
[[ -f "$INVENTORY" ]] || { echo "missing inventory: $INVENTORY" >&2; exit 1; }
[[ "$(yq -r '.kind' "$INVENTORY")" == "proxmox-lxc" ]] || { echo "$HOST is not a proxmox-lxc inventory" >&2; exit 1; }

q() { yq -r "$1" "$INVENTORY"; }
bool01() {
  case "$(q "$1")" in
    true) printf '1\n' ;;
    false) printf '0\n' ;;
    *) echo "expected boolean at $1" >&2; exit 1 ;;
  esac
}

normalize_tags() {
  printf '%s\n' "$1" | tr ';' '\n' | sed '/^$/d' | LC_ALL=C sort | paste -sd ';' -
}

extract_provider_json() {
  python3 -c '
import json
import sys

payload = sys.stdin.read()
decoder = json.JSONDecoder()
candidates = []
for index, character in enumerate(payload):
    if character != "{":
        continue
    try:
        value, _ = decoder.raw_decode(payload[index:])
    except json.JSONDecodeError:
        continue
    if isinstance(value, dict) and all(key in value for key in ("ctid", "name", "node", "tailscale_ip")):
        candidates.append(value)
if not candidates:
    raise SystemExit("provider output did not contain a valid status JSON object")
json.dump(candidates[-1], sys.stdout, separators=(",", ":"))
'
}
CTID="$(q '.spec.placement.ctid')"
TARGET_NODE="$(q '.spec.placement.hypervisor')"
OS_TEMPLATE="$(q '.spec.placement.os_template')"
STORAGE="$(q '.spec.placement.storage')"
CORES="$(q '.spec.resources.cores')"
MEMORY_MB="$(q '.spec.resources.memory_mb')"
SWAP_MB="$(q '.spec.resources.swap_mb')"
DISK_GB="$(q '.spec.resources.disk_gb')"
UNPRIVILEGED="$(bool01 '.spec.lxc.unprivileged')"
NESTING="$(bool01 '.spec.lxc.features.nesting')"
TUN="$(bool01 '.spec.lxc.devices.tun')"
BRIDGE="$(q '.spec.lxc.network.bridge')"
IPV4="$(q '.spec.lxc.network.ipv4')"
TAILSCALE_NAME="$(q '.spec.identity.tailscale_name')"
TAILSCALE_DNS="$(q '.spec.identity.tailscale_dns')"
ONBOOT="$(bool01 '.spec.lxc.onboot')"
PROTECTION="$(bool01 '.spec.lxc.protection')"
EXPECTED_STATE="$(q '.spec.lxc.expected_state // "running"')"
TAGS="$(yq -r '.spec.lxc.tags | join(";")' "$INVENTORY")"
FEATURES="nesting=$NESTING"
NET0="name=eth0,bridge=$BRIDGE,ip=$IPV4,type=veth"
ROOTFS="$STORAGE:$DISK_GB"
TEMPLATE_STORAGE="${OS_TEMPLATE%%:*}"
TEMPLATE_NAME="${OS_TEMPLATE##*/}"

for value in "$CTID" "$TARGET_NODE" "$OS_TEMPLATE" "$STORAGE" "$CORES" "$MEMORY_MB" "$SWAP_MB" "$DISK_GB" "$BRIDGE" "$IPV4" "$TAILSCALE_NAME" "$TAILSCALE_DNS"; do
  [[ -n "$value" && "$value" != null ]] || { echo "incomplete LXC inventory for $HOST" >&2; exit 1; }
done

cat <<EOF
LXC provisioning plan for $HOST
  target:        $TARGET_NODE / CT $CTID
  create source: $OS_TEMPLATE
  rootfs:        $ROOTFS
  resources:     $CORES cores, $MEMORY_MB MiB RAM, $SWAP_MB MiB swap
  isolation:     unprivileged=$UNPRIVILEGED features=$FEATURES tun=$TUN
  network:       $NET0
  policy:        onboot=$ONBOOT protection=$PROTECTION expected_state=$EXPECTED_STATE
  tags:          $TAGS
  provider:      $PROVIDER_DIR
  Tailscale key: $([[ -n "$TAILSCALE_AUTHKEY_FILE" ]] && echo configured || echo required-only-if-absent)
EOF

if [[ "$MODE" == "dry-run" ]]; then
  cat <<'EOF'
DRY RUN: no Proxmox, SSH, Tailscale, service, secret or data mutation was performed.
Apply inspects the cluster first, creates the CT only when its CTID is absent,
refuses identity/storage/isolation drift that cannot be changed safely, and
converges mutable Proxmox settings idempotently.
EOF
  exit 0
fi

cluster_json="$(ssh -o BatchMode=yes -o ConnectTimeout=10 "root@$TARGET_NODE" \
  'pvesh get /cluster/resources --type vm --output-format=json')"
resource="$(jq -c --argjson id "$CTID" '[.[] | select(.vmid == $id)][0] // empty' <<<"$cluster_json")"
TAILSCALE_TARGET="$HOST"

if [[ -n "$resource" ]]; then
  current_node="$(jq -r '.node' <<<"$resource")"
  current_name="$(jq -r '.name' <<<"$resource")"
  [[ "$current_node" == "$TARGET_NODE" ]] || { echo "refusing CT $CTID on unexpected node $current_node" >&2; exit 1; }
  [[ "$current_name" == "$HOST" ]] || { echo "refusing CT $CTID named $current_name, expected $HOST" >&2; exit 1; }
else
  if [[ "$MODE" == check ]]; then
    echo "CT $CTID is absent from the Proxmox cluster" >&2
    exit 1
  fi
  [[ -d "$PROVIDER_DIR" ]] || { echo "missing provider directory: $PROVIDER_DIR" >&2; exit 1; }
  [[ -n "$TAILSCALE_AUTHKEY_FILE" && -s "$TAILSCALE_AUTHKEY_FILE" ]] || {
    echo "CT $CTID is absent; set LXC_TAILSCALE_AUTHKEY_FILE to a non-empty auth-key file" >&2
    exit 1
  }

  if ! ssh -o BatchMode=yes "root@$TARGET_NODE" "pveam list '$TEMPLATE_STORAGE' | grep -Fq '$OS_TEMPLATE'"; then
    echo "OS template $OS_TEMPLATE is absent; downloading $TEMPLATE_NAME on $TARGET_NODE"
    ssh -o BatchMode=yes "root@$TARGET_NODE" \
      "pveam update >/dev/null && pveam available --section system | grep -Fq '$TEMPLATE_NAME' && pveam download '$TEMPLATE_STORAGE' '$TEMPLATE_NAME'"
  fi

  provider_output="$(
    cd "$PROVIDER_DIR"
    just check-syntax >&2
    PROXMOX_NODE="$TARGET_NODE" \
    CREATE_MODE=ostemplate \
    CTID="$CTID" \
    CT_NAME="$HOST" \
    OSTEMPLATE="$OS_TEMPLATE" \
    ROOTFS="$ROOTFS" \
    MEMORY_MB="$MEMORY_MB" \
    CORES="$CORES" \
    SWAP_MB="$SWAP_MB" \
    NET0="$NET0" \
    UNPRIVILEGED="$UNPRIVILEGED" \
    FEATURES="$FEATURES" \
    TAGS="$TAGS" \
    ONBOOT="$ONBOOT" \
    PROTECTION="$PROTECTION" \
    BOOTSTRAP_TAILSCALE=1 \
    TAILSCALE_AUTHKEY_FILE="$TAILSCALE_AUTHKEY_FILE" \
    WAIT_TS_TIMEOUT="$WAIT_TS_TIMEOUT" \
    DESTROY_ON_FAIL=0 \
    just ai-up
  )"
  provider_json="$(extract_provider_json <<<"$provider_output")"
  jq -e --argjson id "$CTID" --arg host "$HOST" --arg node "$TARGET_NODE" \
    '.ctid == $id and .name == $host and .node == $node and (.tailscale_ip | type == "string" and length > 0)' \
    <<<"$provider_json" >/dev/null
  TAILSCALE_TARGET="$(jq -r '.tailscale_ip' <<<"$provider_json")"
fi

config_json="$(ssh -o BatchMode=yes "root@$TARGET_NODE" \
  "pvesh get /nodes/$TARGET_NODE/lxc/$CTID/config --output-format=json")"

actual_hostname="$(jq -r '.hostname' <<<"$config_json")"
actual_ostype="$(jq -r '.ostype' <<<"$config_json")"
actual_arch="$(jq -r '.arch' <<<"$config_json")"
actual_unprivileged="$(jq -r '.unprivileged // 0' <<<"$config_json")"
actual_rootfs="$(jq -r '.rootfs' <<<"$config_json")"
actual_net0="$(jq -r '.net0' <<<"$config_json")"
[[ "$actual_hostname" == "$HOST" ]] || { echo "hostname drift: $actual_hostname != $HOST" >&2; exit 1; }
[[ "$actual_ostype" == debian && "$actual_arch" == amd64 ]] || { echo "OS/architecture drift: $actual_ostype/$actual_arch" >&2; exit 1; }
[[ "$actual_unprivileged" == "$UNPRIVILEGED" ]] || { echo "unprivileged drift requires rebuild; refusing" >&2; exit 1; }
[[ "$actual_rootfs" == "$STORAGE:"* && "$actual_rootfs" == *"size=${DISK_GB}G"* ]] || {
  echo "rootfs drift requires reviewed storage work: $actual_rootfs" >&2
  exit 1
}
[[ "$actual_net0" == *"bridge=$BRIDGE"* && "$actual_net0" == *"ip=$IPV4"* ]] || {
  echo "network drift requires reviewed network work: $actual_net0" >&2
  exit 1
}

if [[ "$MODE" == check ]]; then
  drift=0
  compare_field() {
    local label="$1" actual="$2" expected="$3"
    if [[ "$actual" != "$expected" ]]; then
      echo "drift $label: actual=$actual expected=$expected" >&2
      drift=1
    fi
  }
  compare_field cores "$(jq -r '.cores' <<<"$config_json")" "$CORES"
  compare_field memory "$(jq -r '.memory' <<<"$config_json")" "$MEMORY_MB"
  compare_field swap "$(jq -r '.swap // 0' <<<"$config_json")" "$SWAP_MB"
  compare_field features "$(jq -r '.features // ""' <<<"$config_json")" "$FEATURES"
  compare_field onboot "$(jq -r '.onboot // 0' <<<"$config_json")" "$ONBOOT"
  compare_field protection "$(jq -r '.protection // 0' <<<"$config_json")" "$PROTECTION"
  compare_field tags \
    "$(normalize_tags "$(jq -r '.tags // ""' <<<"$config_json")")" \
    "$(normalize_tags "$TAGS")"
  tun_device="$(jq -r 'any(.lxc[]?; .[0] == "lxc.cgroup2.devices.allow" and .[1] == "c 10:200 rwm")' <<<"$config_json")"
  tun_mount="$(jq -r 'any(.lxc[]?; .[0] == "lxc.mount.entry" and .[1] == "/dev/net/tun dev/net/tun none bind,create=file")' <<<"$config_json")"
  if [[ "$TUN" == 1 && ( "$tun_device" != true || "$tun_mount" != true ) ]]; then
    echo "drift tun: required device or mount declaration is absent" >&2
    drift=1
  elif [[ "$TUN" == 0 && ( "$tun_device" == true || "$tun_mount" == true ) ]]; then
    echo "drift tun: undeclared device or mount remains configured" >&2
    drift=1
  fi
  [[ "$drift" == 0 ]] || exit 1
  actual_state="$(ssh -o BatchMode=yes "root@$TARGET_NODE" "pct status '$CTID' | awk '{print \$2}'")"
  [[ "$actual_state" == "$EXPECTED_STATE" ]] || { echo "power-state drift: actual=$actual_state expected=$EXPECTED_STATE" >&2; exit 1; }
  if [[ "$EXPECTED_STATE" == running ]]; then
    tailscale ssh "root@$TAILSCALE_TARGET" "test \"\$(hostname -s)\" = '$HOST'" >/dev/null
    self_json="$(tailscale ssh "root@$TAILSCALE_TARGET" 'tailscale status --self --json')"
    jq -e --arg name "$TAILSCALE_NAME" --arg dns "$TAILSCALE_DNS" \
      '.Self.HostName == $name and ((.Self.DNSName | sub("\\.$"; "")) == $dns)' \
      <<<"$self_json" >/dev/null || { echo "Tailscale identity drift" >&2; exit 1; }
  fi
  printf 'LXC provisioning check OK: %s (CT %s on %s, %s)\n' "$HOST" "$CTID" "$TARGET_NODE" "$EXPECTED_STATE"
  exit 0
fi

ssh -o BatchMode=yes "root@$TARGET_NODE" \
  "pct set '$CTID' --cores '$CORES' --memory '$MEMORY_MB' --swap '$SWAP_MB' --features '$FEATURES' --onboot '$ONBOOT' --protection '$PROTECTION' --tags '$TAGS' >/dev/null"

if [[ "$TUN" == "1" ]]; then
  ssh -o BatchMode=yes "root@$TARGET_NODE" "CTID='$CTID' bash -s" <<'REMOTE'
set -euo pipefail
config="/etc/pve/lxc/${CTID}.conf"
grep -Fxq 'lxc.cgroup2.devices.allow: c 10:200 rwm' "$config" || printf '%s\n' 'lxc.cgroup2.devices.allow: c 10:200 rwm' >>"$config"
grep -Fxq 'lxc.mount.entry: /dev/net/tun dev/net/tun none bind,create=file' "$config" || printf '%s\n' 'lxc.mount.entry: /dev/net/tun dev/net/tun none bind,create=file' >>"$config"
REMOTE
elif jq -e 'any(.lxc[]?; (.[0] == "lxc.cgroup2.devices.allow" and .[1] == "c 10:200 rwm") or (.[0] == "lxc.mount.entry" and .[1] == "/dev/net/tun dev/net/tun none bind,create=file"))' <<<"$config_json" >/dev/null; then
  echo "refusing to remove existing LXC device declarations implicitly" >&2
  exit 1
fi

current_state="$(ssh -o BatchMode=yes "root@$TARGET_NODE" "pct status '$CTID' | awk '{print \$2}'")"
if [[ "$EXPECTED_STATE" == running ]]; then
  if [[ "$current_state" != running ]]; then
    ssh -o BatchMode=yes "root@$TARGET_NODE" "pct start '$CTID'"
  fi
  deadline=$((SECONDS + WAIT_TS_TIMEOUT))
  until tailscale ssh "root@$TAILSCALE_TARGET" "test \"\$(hostname -s)\" = '$HOST'" >/dev/null 2>&1; do
    (( SECONDS < deadline )) || { echo "timed out waiting for the expected Tailscale identity $HOST" >&2; exit 1; }
    sleep 3
  done
  self_json="$(tailscale ssh "root@$TAILSCALE_TARGET" 'tailscale status --self --json')"
  jq -e --arg name "$TAILSCALE_NAME" --arg dns "$TAILSCALE_DNS" \
    '.Self.HostName == $name and ((.Self.DNSName | sub("\\.$"; "")) == $dns)' \
    <<<"$self_json" >/dev/null || {
      echo "Tailscale identity drift: expected $TAILSCALE_NAME / $TAILSCALE_DNS" >&2
      exit 1
    }
else
  if [[ "$current_state" == running ]]; then
    # A newly created CT has already completed Tailscale bootstrap at this point.
    ssh -o BatchMode=yes "root@$TARGET_NODE" "pct shutdown '$CTID' --timeout 60"
  fi
  ssh -o BatchMode=yes "root@$TARGET_NODE" "pct status '$CTID' | grep -q 'status: stopped'" || {
    echo "failed to converge CT $CTID to stopped" >&2
    exit 1
  }
fi

printf 'LXC provisioning converged: %s (CT %s on %s, %s)\n' "$HOST" "$CTID" "$TARGET_NODE" "$EXPECTED_STATE"

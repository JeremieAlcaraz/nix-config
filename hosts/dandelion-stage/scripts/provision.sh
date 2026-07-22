#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
INVENTORY="$ROOT/hosts/dandelion-stage/inventory.yaml"
CONFIRM="${DANDELION_STAGE_CONFIRM:-}"
RESTIC_GATE_FILE="${DANDELION_STAGE_RESTIC_GATE_FILE:-}"
TAILSCALE_AUTHKEY_FILE="${LXC_TAILSCALE_AUTHKEY_FILE:-}"

case "$MODE" in dry-run|check|apply) ;; *) echo "Usage: provision.sh [dry-run|check|apply]" >&2; exit 2 ;; esac
for command in jq yq ssh; do command -v "$command" >/dev/null || { echo "$command is required" >&2; exit 1; }; done

q() { yq -r "$1" "$INVENTORY"; }
HOST="$(q '.metadata.name')"
NODE="$(q '.spec.placement.hypervisor')"
CTID="$(q '.spec.placement.ctid')"
TEMPLATE="$(q '.spec.placement.os_template')"
STORAGE="$(q '.spec.placement.storage')"
CORES="$(q '.spec.resources.cores')"
MEMORY="$(q '.spec.resources.memory_mb')"
SWAP="$(q '.spec.resources.swap_mb')"
DISK="$(q '.spec.resources.disk_gb')"
BRIDGE="$(q '.spec.lxc.network.bridge')"
TAGS="$(yq -r '.spec.lxc.tags | join(";")' "$INVENTORY")"
TEMPLATE_NAME="${TEMPLATE##*/}"
REMOTE_TEMPLATE="/var/lib/vz/template/cache/$TEMPLATE_NAME"

cat <<EOF
Dandelion staging NixOS LXC plan
  target:       $NODE / CT $CTID
  identity:     $HOST (temporary; canonical dandelion is forbidden)
  image:        Magnolia-built nixosConfigurations.dandelion-stage tarball
  template:     $TEMPLATE
  rootfs:       $STORAGE:$DISK
  resources:    $CORES cores, $MEMORY MiB RAM, $SWAP MiB swap
  network:      $BRIDGE / DHCP / TUN
  policy:       onboot=false protection=true
  restore gate: #622 evidence required before apply
EOF

if [[ "$MODE" == dry-run ]]; then
  cat <<'EOF'
DRY RUN: no build, upload, Proxmox, Tailscale, SSH, service, secret or data mutation was performed.
Apply requires exact confirmation, a Restic gate evidence file and a Tailscale auth-key file.
EOF
  exit 0
fi

cluster_json="$(ssh -o BatchMode=yes -o ConnectTimeout=10 "root@$NODE" 'pvesh get /cluster/resources --type vm --output-format=json')"
resource="$(jq -c --argjson id "$CTID" '[.[] | select(.vmid == $id)][0] // empty' <<<"$cluster_json")"

if [[ "$MODE" == check ]]; then
  [[ -n "$resource" ]] || { echo "CT $CTID is absent" >&2; exit 1; }
  jq -e --arg name "$HOST" --arg node "$NODE" '.name == $name and .node == $node and .type == "lxc"' <<<"$resource" >/dev/null
  config_json="$(ssh -o BatchMode=yes "root@$NODE" "pvesh get /nodes/$NODE/lxc/$CTID/config --output-format=json")"
  jq -e --arg host "$HOST" --argjson cores "$CORES" --argjson memory "$MEMORY" --argjson swap "$SWAP" \
    '.hostname == $host and .cores == $cores and .memory == $memory and .swap == $swap and (.unprivileged // 0) == 1 and (.onboot // 0) == 0 and (.protection // 0) == 1' \
    <<<"$config_json" >/dev/null
  ssh -o BatchMode=yes "$HOST" 'set -e; test "$(hostname -s)" = dandelion-stage; test -f /etc/dandelion-stage/SAFETY; systemctl is-active --quiet tailscaled.service'
  echo "Dandelion staging provisioning check OK"
  exit 0
fi

[[ "$CONFIRM" == "$HOST:$CTID" ]] || { echo "set DANDELION_STAGE_CONFIRM=$HOST:$CTID" >&2; exit 1; }
[[ -s "$RESTIC_GATE_FILE" ]] || { echo "set DANDELION_STAGE_RESTIC_GATE_FILE to reviewed #622 evidence" >&2; exit 1; }
grep -Fxq 'three-automatic-restic-runs-verified' "$RESTIC_GATE_FILE" || { echo "Restic gate evidence is not approved" >&2; exit 1; }
[[ -s "$TAILSCALE_AUTHKEY_FILE" ]] || { echo "set LXC_TAILSCALE_AUTHKEY_FILE to a non-empty file" >&2; exit 1; }
[[ -z "$resource" ]] || { echo "CT $CTID already exists; use host-apply/check instead" >&2; exit 1; }

ssh -o BatchMode=yes magnolia "bash -lc 'set -euo pipefail; cd /etc/nixos; sudo git fetch origin; sudo git reset --hard origin/main; rm -f result-dandelion-stage; nix build .#nixosConfigurations.dandelion-stage.config.system.build.tarball -o result-dandelion-stage; find -L result-dandelion-stage/tarball -maxdepth 1 -type f -print -quit'" > /tmp/dandelion-stage-tarball-path
TARBALL_PATH="$(tail -1 /tmp/dandelion-stage-tarball-path)"
[[ -n "$TARBALL_PATH" ]] || { echo "Magnolia did not produce a tarball path" >&2; exit 1; }

ssh -o BatchMode=yes magnolia "cat '$TARBALL_PATH'" | ssh -o BatchMode=yes "root@$NODE" "set -euo pipefail; umask 022; tmp='${REMOTE_TEMPLATE}.tmp'; cat >\"\$tmp\"; test -s \"\$tmp\"; mv -f \"\$tmp\" '$REMOTE_TEMPLATE'"

ssh -o BatchMode=yes "root@$NODE" "set -euo pipefail
  pct create '$CTID' '$TEMPLATE' --hostname '$HOST' --ostype unmanaged --arch amd64 \
    --rootfs '$STORAGE:$DISK' --cores '$CORES' --memory '$MEMORY' --swap '$SWAP' \
    --unprivileged 1 --features nesting=0 --net0 'name=eth0,bridge=$BRIDGE,ip=dhcp,type=veth' \
    --onboot 0 --protection 1 --tags '$TAGS'
  config='/etc/pve/lxc/${CTID}.conf'
  grep -Fxq 'lxc.cgroup2.devices.allow: c 10:200 rwm' \"\$config\" || echo 'lxc.cgroup2.devices.allow: c 10:200 rwm' >>\"\$config\"
  grep -Fxq 'lxc.mount.entry: /dev/net/tun dev/net/tun none bind,create=file' \"\$config\" || echo 'lxc.mount.entry: /dev/net/tun dev/net/tun none bind,create=file' >>\"\$config\"
  grep -Fxq 'lxc.apparmor.profile: unconfined' \"\$config\" || echo 'lxc.apparmor.profile: unconfined' >>\"\$config\"
  grep -Fxq 'lxc.cap.drop:' \"\$config\" || echo 'lxc.cap.drop:' >>\"\$config\"
  grep -Fxq 'lxc.mount.auto: proc:rw sys:rw' \"\$config\" || echo 'lxc.mount.auto: proc:rw sys:rw' >>\"\$config\"
  pct start '$CTID'"

for _ in $(seq 1 60); do
  if ssh -o BatchMode=yes "root@$NODE" "pct exec '$CTID' -- systemctl is-active --quiet tailscaled.service" >/dev/null 2>&1; then break; fi
  sleep 3
done

cat "$TAILSCALE_AUTHKEY_FILE" | ssh -o BatchMode=yes "root@$NODE" "pct exec '$CTID' -- bash -lc 'umask 077; cat >/run/tailscale-authkey; tailscale up --auth-key=file:/run/tailscale-authkey --hostname=dandelion-stage --accept-dns=true; rm -f /run/tailscale-authkey'"

for _ in $(seq 1 80); do
  if ssh -o BatchMode=yes "$HOST" 'test "$(hostname -s)" = dandelion-stage' >/dev/null 2>&1; then break; fi
  sleep 3
done
ssh -o BatchMode=yes "$HOST" 'test "$(hostname -s)" = dandelion-stage; sudo mkdir -p /etc/nixos; if [[ ! -d /etc/nixos/.git ]]; then sudo git clone http://host.tailnet.example:3000/jeremiealcaraz/infra.git /etc/nixos; fi; test -f /etc/dandelion-stage/SAFETY'

printf 'Dandelion staging LXC provisioned safely: %s (CT %s on %s)\n' "$HOST" "$CTID" "$NODE"

#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: scaffold.sh --host NAME --workload NAME --ctid ID --hypervisor NAME --port PORT [options]

Options:
  --mode dry-run|apply       Default: dry-run
  --service template|minimal|empty
                             Default: template
  --environment NAME         Default: production
  --runtime NAME             Default: process-compose
  --code-source remote|mutagen|sync|local|deployed|unknown
                             Default: remote (see docs/reference/code-source-models.md)
  --os-template VOLUME       Default: local:vztmpl/debian-12-standard_12.12-1_amd64.tar.zst
  --onboot true|false        Default: true
  --protection true|false    Default: false
  --template-host NAME       Default: seedling
  --template-ctid ID         Default: 106
  --template-node NAME       Default: crocus
  --cores N                  Default: 1
  --memory-mb N              Default: 1024
  --swap-mb N                Default: 512
  --disk-gb N                Default: 16
  --root PATH                Repository root override for tests

This command only creates local repository files. It never contacts Proxmox,
Tailscale, SSH, systemd, or application services. Apply must be explicit.
EOF
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
HOST=""
WORKLOAD=""
CTID=""
HYPERVISOR=""
PORT=""
MODE="dry-run"
SERVICE_MODE="template"
ENVIRONMENT="production"
WORKLOAD_RUNTIME="process-compose"
CODE_SOURCE="remote"
OS_TEMPLATE="local:vztmpl/debian-12-standard_12.12-1_amd64.tar.zst"
ONBOOT="true"
PROTECTION="false"
TEMPLATE_HOST="seedling"
TEMPLATE_CTID="106"
TEMPLATE_NODE="crocus"
CORES="1"
MEMORY_MB="1024"
SWAP_MB="512"
DISK_GB="16"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --host) HOST="${2:?missing value for --host}"; shift 2 ;;
    --workload) WORKLOAD="${2:?missing value for --workload}"; shift 2 ;;
    --ctid) CTID="${2:?missing value for --ctid}"; shift 2 ;;
    --hypervisor) HYPERVISOR="${2:?missing value for --hypervisor}"; shift 2 ;;
    --port) PORT="${2:?missing value for --port}"; shift 2 ;;
    --mode) MODE="${2:?missing value for --mode}"; shift 2 ;;
    --service) SERVICE_MODE="${2:?missing value for --service}"; shift 2 ;;
    --environment) ENVIRONMENT="${2:?missing value for --environment}"; shift 2 ;;
    --runtime) WORKLOAD_RUNTIME="${2:?missing value for --runtime}"; shift 2 ;;
    --code-source) CODE_SOURCE="${2:?missing value for --code-source}"; shift 2 ;;
    --os-template) OS_TEMPLATE="${2:?missing value for --os-template}"; shift 2 ;;
    --onboot) ONBOOT="${2:?missing value for --onboot}"; shift 2 ;;
    --protection) PROTECTION="${2:?missing value for --protection}"; shift 2 ;;
    --template-host) TEMPLATE_HOST="${2:?missing value for --template-host}"; shift 2 ;;
    --template-ctid) TEMPLATE_CTID="${2:?missing value for --template-ctid}"; shift 2 ;;
    --template-node) TEMPLATE_NODE="${2:?missing value for --template-node}"; shift 2 ;;
    --cores) CORES="${2:?missing value for --cores}"; shift 2 ;;
    --memory-mb) MEMORY_MB="${2:?missing value for --memory-mb}"; shift 2 ;;
    --swap-mb) SWAP_MB="${2:?missing value for --swap-mb}"; shift 2 ;;
    --disk-gb) DISK_GB="${2:?missing value for --disk-gb}"; shift 2 ;;
    --root) ROOT="$(cd "${2:?missing value for --root}" && pwd)"; shift 2 ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

for value in "$HOST" "$WORKLOAD" "$HYPERVISOR" "$TEMPLATE_HOST" "$TEMPLATE_NODE"; do
  if [[ ! "$value" =~ ^[a-z][a-z0-9-]*$ ]]; then
    echo "Invalid or missing host/workload name: ${value:-<empty>}" >&2
    exit 2
  fi
done

for value in "$CTID" "$PORT" "$TEMPLATE_CTID" "$CORES" "$MEMORY_MB" "$SWAP_MB" "$DISK_GB"; do
  if [[ ! "$value" =~ ^[0-9]+$ ]]; then
    echo "Expected a non-negative integer, got: ${value:-<empty>}" >&2
    exit 2
  fi
done

(( CTID >= 100 )) || { echo "CTID must be >= 100" >&2; exit 2; }
(( TEMPLATE_CTID >= 100 )) || { echo "template CTID must be >= 100" >&2; exit 2; }
(( PORT >= 1 && PORT <= 65535 )) || { echo "port must be between 1 and 65535" >&2; exit 2; }
(( CORES >= 1 && MEMORY_MB >= 1 && DISK_GB >= 1 )) || {
  echo "cores, memory and disk must be >= 1" >&2
  exit 2
}

case "$MODE" in dry-run|apply) ;; *) echo "Invalid mode: $MODE" >&2; exit 2 ;; esac
case "$SERVICE_MODE" in template|minimal|empty) ;; *) echo "Invalid service mode: $SERVICE_MODE" >&2; exit 2 ;; esac
case "$ENVIRONMENT" in production|development|lab|sandbox|personal) ;; *) echo "Invalid environment: $ENVIRONMENT" >&2; exit 2 ;; esac
case "$WORKLOAD_RUNTIME" in native-systemd|process-compose|podman|nerdctl|external|none) ;; *) echo "Invalid runtime: $WORKLOAD_RUNTIME" >&2; exit 2 ;; esac
case "$CODE_SOURCE" in remote|mutagen|sync|local|deployed|unknown) ;; *) echo "Invalid code source: $CODE_SOURCE" >&2; exit 2 ;; esac
case "$ONBOOT" in true|false) ;; *) echo "Invalid onboot value: $ONBOOT" >&2; exit 2 ;; esac
case "$PROTECTION" in true|false) ;; *) echo "Invalid protection value: $PROTECTION" >&2; exit 2 ;; esac
[[ "$OS_TEMPLATE" =~ ^[a-zA-Z0-9._-]+:vztmpl/[a-zA-Z0-9._-]+$ ]] || { echo "Invalid OS template volume: $OS_TEMPLATE" >&2; exit 2; }

HOST_DIR="$ROOT/hosts/$HOST"
HOST_TEMPLATE="$SCRIPT_DIR/templates/host"
SERVICE_TEMPLATE="$SCRIPT_DIR/templates/service"

if [[ -e "$HOST_DIR" ]]; then
  echo "Refusing to overwrite existing host directory: $HOST_DIR" >&2
  exit 1
fi

print_plan() {
  cat <<EOF
$(printf '%s' "$MODE" | tr '[:lower:]' '[:upper:]'): scaffold first-class LXC host
  host:       $HOST
  workload:   $WORKLOAD
  target:     $HOST_DIR
  parent:     $HYPERVISOR
  CTID:       $CTID
  service:    $SERVICE_MODE ($WORKLOAD_RUNTIME)
  code:       $CODE_SOURCE
  environment:$ENVIRONMENT
  source:     $OS_TEMPLATE
  lifecycle:  onboot=$ONBOOT protection=$PROTECTION

Local files only. No remote command will run.
EOF
  printf '  create:     %s\n' \
    "hosts/$HOST/inventory.yaml" \
    "hosts/$HOST/capabilities.yaml" \
    "hosts/$HOST/README.md" \
    "hosts/$HOST/runbook.md" \
    "hosts/$HOST/scripts/provision.sh" \
    "hosts/$HOST/scripts/apply.sh" \
    "hosts/$HOST/scripts/check.sh" \
    "hosts/$HOST/secrets/$HOST.yaml.example"
  if [[ "$SERVICE_MODE" == "template" ]]; then
    printf '  create:     %s\n' "hosts/$HOST/services/$WORKLOAD/{README.md,process-compose.yml,.env.template,release.conf,check.sh,secrets/$WORKLOAD.yaml.example}"
  elif [[ "$SERVICE_MODE" == "minimal" ]]; then
    printf '  create:     %s\n' "hosts/$HOST/services/$WORKLOAD/README.md"
  else
    printf '  create:     %s\n' "hosts/$HOST/services/ (empty; intended for a following migration move)"
  fi
}

print_plan
[[ "$MODE" == "apply" ]] || exit 0

mkdir -p "$HOST_DIR/scripts" "$HOST_DIR/services" "$HOST_DIR/secrets"

render_host() {
  local source="$1" destination="$2"
  sed \
    -e "s/HOST_NAME/$HOST/g" \
    -e "s/WORKLOAD_CODE_SOURCE/$CODE_SOURCE/g" \
    -e "s/WORKLOAD_NAME/$WORKLOAD/g" \
    -e "s/HYPERVISOR_NAME/$HYPERVISOR/g" \
    -e "s/ENVIRONMENT_NAME/$ENVIRONMENT/g" \
    -e "s/WORKLOAD_RUNTIME/$WORKLOAD_RUNTIME/g" \
    -e "s#OS_TEMPLATE_VOLUME#$OS_TEMPLATE#g" \
    -e "s/ONBOOT_VALUE/$ONBOOT/g" \
    -e "s/PROTECTION_VALUE/$PROTECTION/g" \
    -e "s/TEMPLATE_HOST/$TEMPLATE_HOST/g" \
    -e "s/TEMPLATE_CTID/$TEMPLATE_CTID/g" \
    -e "s/TEMPLATE_NODE/$TEMPLATE_NODE/g" \
    -e "s/CPU_CORES/$CORES/g" \
    -e "s/MEMORY_MB/$MEMORY_MB/g" \
    -e "s/SWAP_MB/$SWAP_MB/g" \
    -e "s/DISK_GB/$DISK_GB/g" \
    -e "s/APP_PORT/$PORT/g" \
    -e "s/CTID/$CTID/g" \
    "$source" > "$destination"
}

render_service() {
  local source="$1" destination="$2"
  sed -e "s/APP_NAME/$WORKLOAD/g" -e "s/APP_PORT/$PORT/g" "$source" > "$destination"
}

render_host "$HOST_TEMPLATE/inventory.yaml" "$HOST_DIR/inventory.yaml"
render_host "$HOST_TEMPLATE/capabilities.yaml" "$HOST_DIR/capabilities.yaml"
render_host "$HOST_TEMPLATE/README.md" "$HOST_DIR/README.md"
render_host "$HOST_TEMPLATE/runbook.md" "$HOST_DIR/runbook.md"
render_host "$HOST_TEMPLATE/scripts/provision.sh" "$HOST_DIR/scripts/provision.sh"
render_host "$HOST_TEMPLATE/scripts/apply.sh" "$HOST_DIR/scripts/apply.sh"
render_host "$HOST_TEMPLATE/scripts/check.sh" "$HOST_DIR/scripts/check.sh"
render_host "$HOST_TEMPLATE/secrets.yaml.example" "$HOST_DIR/secrets/$HOST.yaml.example"
chmod +x "$HOST_DIR/scripts/"*.sh

if [[ "$SERVICE_MODE" == "template" ]]; then
  SERVICE_DIR="$HOST_DIR/services/$WORKLOAD"
  mkdir -p "$SERVICE_DIR/secrets"
  render_service "$SERVICE_TEMPLATE/README.md" "$SERVICE_DIR/README.md"
  render_service "$SERVICE_TEMPLATE/process-compose.yml" "$SERVICE_DIR/process-compose.yml"
  render_service "$SERVICE_TEMPLATE/.env.template" "$SERVICE_DIR/.env.template"
  render_service "$SERVICE_TEMPLATE/release.conf" "$SERVICE_DIR/release.conf"
  render_service "$SERVICE_TEMPLATE/check.sh" "$SERVICE_DIR/check.sh"
  render_service "$SERVICE_TEMPLATE/secrets.yaml.example" "$SERVICE_DIR/secrets/$WORKLOAD.yaml.example"
  chmod +x "$SERVICE_DIR/check.sh"
elif [[ "$SERVICE_MODE" == "minimal" ]]; then
  SERVICE_DIR="$HOST_DIR/services/$WORKLOAD"
  mkdir -p "$SERVICE_DIR"
  render_service "$SERVICE_TEMPLATE/README.md" "$SERVICE_DIR/README.md"
fi

cat <<EOF

Created local scaffold: $HOST_DIR

Required before cutover:
1. Implement the host-specific provision/apply/check scripts.
2. Declare backup and restore.
3. Add the Notion Machines page ID.
4. Ensure the parent/template inventories are v1 or use the migration compatibility plan.
5. Examiner les dépendances du workload selon docs/reference/inventory/host-inventory-v1.md ; le scaffold reste unreviewed, jamais une absence confirmée.
6. Run: just inventory-validate --strict
7. Run: just fleet-index-generate && just fleet-index-check
EOF

#!/usr/bin/env bash
# Publish the generated non-secret MimiRemind consumer registry on Calendula.
set -euo pipefail

MODE="${1:-plan}"
CONFIRMATION="${2:-}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
REGISTRY="${MIMIREMIND_REGISTRY_FILE:-$ROOT/ops/mimiremind/generated/consumers.json}"
RELEASE="${CALENDULA_RELEASE_FILE:-$ROOT/hosts/calendula/services/mimiremind/release.json}"
CROCUS_HOST="${CALENDULA_CROCUS_HOST:-crocus}"
CTID="${CALENDULA_CTID:-110}"
STABLE_URL="${CALENDULA_STABLE_URL:-https://host.tailnet.example}"
SSH_BIN="${SSH_BIN:-ssh}"
SCP_BIN="${SCP_BIN:-scp}"
RUNTIME_REGISTRY=/etc/mimiremind/consumers.json
ENV_FILE=/opt/reminderd/.env
SERVICE=reminderd.service

case "$MODE" in
  plan|apply|rollback) ;;
  *) echo "Usage: $0 [plan|apply|rollback] [exact-confirmation]" >&2; exit 2 ;;
esac

log() { printf '[calendula-mimiremind-consumers] %s\n' "$*"; }
remote() { "$SSH_BIN" -o BatchMode=yes "$CROCUS_HOST" "$@"; }

[[ -f "$REGISTRY" ]] || { echo "missing generated registry: $REGISTRY" >&2; exit 1; }
[[ -f "$RELEASE" ]] || { echo "missing release declaration: $RELEASE" >&2; exit 1; }
python3 -m json.tool "$REGISTRY" >/dev/null
"$ROOT/scripts/mimiremind/consumer-registry.py" check --root "$ROOT" --output "$REGISTRY" >/dev/null
REGISTRY_SHA="$(shasum -a 256 "$REGISTRY" | awk '{print $1}')"
BINARY_SHA="$(jq -er '.binarySha256' "$RELEASE")"
[[ "$REGISTRY_SHA" =~ ^[0-9a-f]{64}$ && "$BINARY_SHA" =~ ^[0-9a-f]{64}$ ]] || {
  echo "invalid registry or binary checksum" >&2
  exit 1
}
ROLLBACK_DIR="/opt/reminderd/rollback/consumer-registry/$REGISTRY_SHA"

print_plan() {
  cat <<EOF
Calendula MimiRemind consumer registry
  CT:                $CROCUS_HOST/$CTID
  desired registry:  $REGISTRY
  registry sha256:   $REGISTRY_SHA
  runtime registry:  $RUNTIME_REGISTRY
  environment:       $ENV_FILE (preserved mode 0600)
  binary sha256:     $BINARY_SHA (must remain unchanged)
  service:           $SERVICE

The first activation restarts reminderd.service. Later registry-only updates are
read dynamically and do not restart or rebuild the daemon.

Approval boundaries:
  apply:    $0 apply registry:$REGISTRY_SHA
  rollback: $0 rollback rollback:$REGISTRY_SHA
EOF
}

if [[ "$MODE" == plan ]]; then
  print_plan
  log "plan verified; no SSH or runtime mutation performed"
  exit 0
fi

expected="registry:$REGISTRY_SHA"
[[ "$MODE" == rollback ]] && expected="rollback:$REGISTRY_SHA"
[[ "$CONFIRMATION" == "$expected" ]] || {
  echo "exact confirmation required: $0 $MODE $expected" >&2
  exit 2
}

# Runtime changes must come from the committed generated declaration. Unrelated
# local work is permitted, but consumer inputs and output must match HEAD.
for tracked in \
  ops/mimiremind/consumers/v1.schema.json \
  ops/mimiremind/consumers/manifests/mimirelation.yaml \
  ops/mimiremind/consumers/manifests/pi-local.yaml \
  ops/mimiremind/consumers/manifests/pi-worker.yaml \
  ops/mimiremind/generated/consumers.json; do
  git -C "$ROOT" ls-files --error-unmatch "$tracked" >/dev/null 2>&1 || {
    echo "consumer declaration must be committed before runtime mutation: $tracked" >&2
    exit 1
  }
done
git -C "$ROOT" diff --quiet HEAD -- ops/mimiremind || {
  echo "consumer declarations differ from committed HEAD" >&2
  exit 1
}

if [[ "$MODE" == apply ]]; then
  work="$(mktemp -d)"
  trap 'rm -rf "${work:-}"' EXIT
  cp "$REGISTRY" "$work/consumers.json"
  remote_tmp="/tmp/mimiremind-consumers-$REGISTRY_SHA.json"

  remote "pct status '$CTID' | grep -q 'status: running'; pct exec '$CTID' -- systemctl is-active --quiet '$SERVICE'; pct exec '$CTID' -- test -f '$ENV_FILE'; pct exec '$CTID' -- sh -lc 'echo \"$BINARY_SHA  /opt/reminderd/reminderd\" | sha256sum -c - >/dev/null'"
  "$SCP_BIN" -q "$work/consumers.json" "$CROCUS_HOST:$remote_tmp"
  remote "pct push '$CTID' '$remote_tmp' '/tmp/mimiremind-consumers-$REGISTRY_SHA.json' --perms 0644; rm -f '$remote_tmp'; pct exec '$CTID' -- bash -s -- '$REGISTRY_SHA' '$RUNTIME_REGISTRY' '$ENV_FILE' '$SERVICE' '$ROLLBACK_DIR'" <<'REMOTE_APPLY'
set -euo pipefail
EXPECTED_SHA="$1"; REGISTRY="$2"; ENV_FILE="$3"; SERVICE="$4"; ROLLBACK_DIR="$5"
CANDIDATE="/tmp/mimiremind-consumers-$EXPECTED_SHA.json"
exec 9>/run/mimiremind-consumer-registry.lock
flock -n 9 || { echo "another consumer registry operation is running" >&2; exit 75; }
echo "$EXPECTED_SHA  $CANDIDATE" | sha256sum -c - >/dev/null
python3 - "$CANDIDATE" <<'PY'
import json
import sys
with open(sys.argv[1], encoding="utf-8") as handle:
    registry = json.load(handle)
assert registry.get("version") == 1 and isinstance(registry.get("consumers"), list)
PY
test -f "$ENV_FILE"
test "$(stat -c '%a' "$ENV_FILE")" = 600
if [[ ! -d "$ROLLBACK_DIR" ]]; then
  install -d -m 0700 "$ROLLBACK_DIR"
  install -m 0600 "$ENV_FILE" "$ROLLBACK_DIR/environment.before"
  if [[ -f "$REGISTRY" ]]; then
    install -m 0644 "$REGISTRY" "$ROLLBACK_DIR/consumers.before.json"
    : >"$ROLLBACK_DIR/registry-existed"
  fi
fi
install -d -m 0755 "$(dirname "$REGISTRY")"
install -m 0644 "$CANDIDATE" "$REGISTRY.new"
mv -f "$REGISTRY.new" "$REGISTRY"
rm -f "$CANDIDATE"
restart=0
if ! grep -Fqx "MIMIREMIND_CONSUMERS_FILE=$REGISTRY" "$ENV_FILE"; then
  awk '!/^MIMIREMIND_CONSUMERS_FILE=/' "$ENV_FILE" >"$ENV_FILE.new"
  printf 'MIMIREMIND_CONSUMERS_FILE=%s\n' "$REGISTRY" >>"$ENV_FILE.new"
  chmod 0600 "$ENV_FILE.new"
  chown root:root "$ENV_FILE.new"
  mv -f "$ENV_FILE.new" "$ENV_FILE"
  restart=1
fi
echo "$EXPECTED_SHA  $REGISTRY" | sha256sum -c - >/dev/null
if [[ "$restart" -eq 1 ]]; then
  systemctl restart "$SERVICE"
fi
for _ in $(seq 1 20); do
  curl -fsS --max-time 2 http://127.0.0.1:8787/ready | grep -q '"ok"[[:space:]]*:[[:space:]]*true' && exit 0
  sleep 1
done
echo "MimiRemind did not become ready" >&2
exit 1
REMOTE_APPLY

  # The stable endpoint proves Tailscale Serve identity and the dashboard read model.
  observed="$(curl -fsS --max-time 12 "$STABLE_URL/dashboard/api/consumers")"
  desired_view="$(jq -c '[.consumers[] | {id,display_name,kind,environment,host}] | sort_by(.id)' "$REGISTRY")"
  observed_view="$(jq -c '[.[] | select(.classification == "configured") | {id,display_name,kind,environment,host}] | sort_by(.id)' <<<"$observed")"
  [[ "$observed_view" == "$desired_view" ]] || {
    echo "dashboard consumers differ from desired registry" >&2
    exit 1
  }
  remote "pct exec '$CTID' -- sh -lc 'echo \"$BINARY_SHA  /opt/reminderd/reminderd\" | sha256sum -c - >/dev/null'"
  log "registry installed atomically; dashboard matches desired consumers; binary unchanged"
  exit 0
fi

remote "pct exec '$CTID' -- bash -s -- '$REGISTRY_SHA' '$RUNTIME_REGISTRY' '$ENV_FILE' '$SERVICE' '$ROLLBACK_DIR'" <<'REMOTE_ROLLBACK'
set -euo pipefail
EXPECTED_SHA="$1"; REGISTRY="$2"; ENV_FILE="$3"; SERVICE="$4"; ROLLBACK_DIR="$5"
exec 9>/run/mimiremind-consumer-registry.lock
flock -n 9 || { echo "another consumer registry operation is running" >&2; exit 75; }
test -d "$ROLLBACK_DIR"
test -f "$ROLLBACK_DIR/environment.before"
install -m 0600 "$ROLLBACK_DIR/environment.before" "$ENV_FILE.new"
mv -f "$ENV_FILE.new" "$ENV_FILE"
if [[ -f "$ROLLBACK_DIR/registry-existed" ]]; then
  test -f "$ROLLBACK_DIR/consumers.before.json"
  install -d -m 0755 "$(dirname "$REGISTRY")"
  install -m 0644 "$ROLLBACK_DIR/consumers.before.json" "$REGISTRY.new"
  mv -f "$REGISTRY.new" "$REGISTRY"
else
  rm -f "$REGISTRY"
fi
systemctl restart "$SERVICE"
for _ in $(seq 1 20); do
  curl -fsS --max-time 2 http://127.0.0.1:8787/ready | grep -q '"ok"[[:space:]]*:[[:space:]]*true' && exit 0
  sleep 1
done
echo "MimiRemind did not become ready after rollback" >&2
exit 1
REMOTE_ROLLBACK
remote "pct exec '$CTID' -- sh -lc 'echo \"$BINARY_SHA  /opt/reminderd/reminderd\" | sha256sum -c - >/dev/null'"
log "previous registry and environment restored; binary and SQLite were untouched"
